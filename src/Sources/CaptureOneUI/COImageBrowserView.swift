import SwiftUI
import AppCoreShared
import DataCore

/// Compatibility class for managing browser data source.
public class CImageBrowser: ObservableObject {
    @Published public var dataSource: [ImageBase] = []
    public init() {}
}

/// Reconstructed high-performance Multi-Mode Browser (WF-501).
/// Matches Capture One 16.7.4 specifications for Grid, Filmstrip, and List modes.
public struct COImageBrowserView: View {

    @ObservedObject var browser: CImageBrowser
    @Binding var predicate: COFilterPredicate
    @Binding var selectedVariant: VariantBase?
    
    @ObservedObject var searchManager = SearchManager.shared
    @ObservedObject var workspaceManager = COWorkspaceManager.shared
    @ObservedObject var zoomStore = ImageBrowserZoomLevelStore.shared
    @ObservedObject var commands = AppCommandCenter.shared
    @StateObject private var interactor = ImageBrowserInteractor()
    @StateObject private var groupingAI = COImageGroupingAI()
    @State private var sortOrder: String = "filename"
    @State private var groupingMode: String = "none"

    public init(browser: CImageBrowser, predicate: Binding<COFilterPredicate>, selectedVariant: Binding<VariantBase?>) {
        self.browser = browser
        self._predicate = predicate
        self._selectedVariant = selectedVariant
    }

    var filteredImages: [ImageBase] {
        // Collect all primary variants from the browser's data source
        let allVariants = browser.dataSource.compactMap { $0.primaryVariant }
        
        // Filter via SearchManager
        let filteredVariants = searchManager.filter(allVariants)
        
        // Map back to images
        let filteredVariantIDs = Set(filteredVariants.map { $0.variantUUID })
        return browser.dataSource.filter { image in
            guard let primary = image.primaryVariant else { return false }
            return filteredVariantIDs.contains(primary.variantUUID)
                && CollectionGraphLoader.matches(image, predicate: predicate)
        }
    }

    private var orderedImages: [ImageBase] {
        let images = filteredImages
        switch sortOrder {
        case "rating":
            return images.sorted {
                let lhsRating = $0.primaryVariant?.rating ?? 0
                let rhsRating = $1.primaryVariant?.rating ?? 0
                if lhsRating != rhsRating { return lhsRating > rhsRating }
                return $0.displayName.lowercased() < $1.displayName.lowercased()
            }
        case "colorTag":
            return images.sorted {
                let lhsTag = $0.primaryVariant?.colorTag.rawValue ?? 0
                let rhsTag = $1.primaryVariant?.colorTag.rawValue ?? 0
                if lhsTag != rhsTag { return lhsTag > rhsTag }
                return $0.displayName.lowercased() < $1.displayName.lowercased()
            }
        case "date":
            return images.sorted {
                let lhsDate = $0.captureDate ?? .distantPast
                let rhsDate = $1.captureDate ?? .distantPast
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return $0.displayName.lowercased() < $1.displayName.lowercased()
            }
        default:
            return images.sorted { $0.displayName.lowercased() < $1.displayName.lowercased() }
        }
    }

    private struct BrowserSection: Identifiable {
        let id = UUID()
        let title: String
        let images: [ImageBase]
    }

    // TODO: Match Capture One browser grouping parity:
    // - Use full bucket taxonomy (Today/Yesterday/This Week/This Month/Older) and locale-aware labels.
    // - Support section collapsing + list-view grouping headers.
    // - Similarity grouping should honor the original AI thresholds and group naming rules.
    private var groupedSections: [BrowserSection] {
        switch groupingMode {
        case "date":
            return groupByDate(images: orderedImages)
        case "similarity":
            return groupBySimilarity(images: orderedImages)
        default:
            return [BrowserSection(title: "", images: orderedImages)]
        }
    }
    public var body: some View {
        VStack(spacing: 0) {
            browserToolbar
            
            Divider().background(Color.black)
            
            // Mode Dispatcher
            Group {
                switch workspaceManager.activeWorkspace.chromeState.browserMode {
                case 1: // Filmstrip
                    if groupingMode == "none" {
                        COBrowserFilmstripView(
                            images: orderedImages,
                            selectedVariant: $selectedVariant,
                            interactor: interactor,
                            zoomStore: zoomStore
                        )
                    } else {
                        groupedFilmstripView(sections: groupedSections)
                    }
                case 2: // List
                    COBrowserListView(
                        images: orderedImages,
                        selectedVariant: $selectedVariant,
                        interactor: interactor
                    )
                default: // Grid
                    if groupingMode == "none" {
                        COBrowserGridView(
                            images: orderedImages,
                            selectedVariant: $selectedVariant,
                            interactor: interactor,
                            zoomStore: zoomStore
                        )
                    } else {
                        groupedGridView(sections: groupedSections)
                    }
                }
            }
            
            Divider().background(Color.black)
            browserFooter
        }
        .background(CaptureOneTheme.Colors.browserBackground)
        .onAppear { refreshBrowserState() }
        .onChange(of: browser.dataSource) { _ in refreshBrowserState() }
        .onChange(of: sortOrder) { _ in refreshBrowserState() }
        .onChange(of: groupingMode) { _ in refreshBrowserState() }
        .onReceive(searchManager.$criteria) { _ in refreshBrowserState() }
        .onChange(of: predicate) { _ in refreshBrowserState() }
        .onReceive(NotificationCenter.default.publisher(for: .DCVariantMetadataDidChange)) { _ in
            refreshBrowserState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .DCImageNameDidPersist)) { _ in
            refreshBrowserState()
        }
        .onChange(of: interactor.selectedVariants) { newSelection in
            commands.updateSelectedVariantsForExport(from: newSelection)
        }
    }
    
    // MARK: - Toolbar
    private var browserToolbar: some View {
        GeometryReader { geometry in
            HStack(spacing: geometry.size.width > 400 ? 12 : 4) {
                // Mode Switcher - Hide if very narrow
                if geometry.size.width > 220 {
                    Picker("", selection: Binding(
                        get: { workspaceManager.activeWorkspace.chromeState.browserMode },
                        set: { workspaceManager.activeWorkspace.chromeState.browserMode = $0; workspaceManager.saveWorkspace() }
                    )) {
                        Image(systemName: "square.grid.3x3.fill").tag(0)
                        Image(systemName: "rectangle.grid.1x2.fill").tag(1)
                        Image(systemName: "list.bullet").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: geometry.size.width > 300 ? 100 : 80)
                    .scaleEffect(0.8)
                }
                
                // Search Field (WF-501) - Flexible width
                HStack {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundColor(.gray)
                    if geometry.size.width > 200 {
                        TextField("Search", text: $searchManager.criteria.searchText)
                            .font(.system(size: 11))
                            .textFieldStyle(.plain)
                            .frame(maxWidth: 120)
                    }
                    
                    if !searchManager.criteria.searchText.isEmpty {
                        Button(action: { searchManager.criteria.searchText = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.gray)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(Color.white.opacity(0.05))
                .cornerRadius(4)
                
                Spacer(minLength: 0)
                
                // Zoom Slider (Only for Grid/Filmstrip) - Lower threshold to 150px
                if workspaceManager.activeWorkspace.chromeState.browserMode != 2 && geometry.size.width > 150 {
                    HStack(spacing: 4) {
                        Image(systemName: "photo").font(.system(size: 8))
                        Slider(value: $zoomStore.thumbnailSize, in: 80...400)
                            .frame(width: geometry.size.width > 250 ? 80 : 50)
                            .accentColor(CaptureOneTheme.Colors.activeHighlight)
                        Image(systemName: "photo").font(.system(size: 12))
                    }
                }
                
                // Labels Toggle
                Button(action: { 
                    workspaceManager.activeWorkspace.chromeState.browserLabelsShown.toggle()
                    workspaceManager.saveWorkspace()
                }) {
                    Image(systemName: workspaceManager.activeWorkspace.chromeState.browserLabelsShown ? "text.bubble.fill" : "text.bubble")
                        .font(.system(size: 12))
                        .foregroundColor(workspaceManager.activeWorkspace.chromeState.browserLabelsShown ? CaptureOneTheme.Colors.activeHighlight : .gray)
                }
                .buttonStyle(.plain)
                
                // Live Favorites Toggle
                Button(action: { 
                    searchManager.criteria.showLiveFavorites.toggle()
                }) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 11))
                        .foregroundColor(searchManager.criteria.showLiveFavorites ? .red : .gray)
                }
                .buttonStyle(.plain)
                .help("Live Favorites (5-star or Consensus 4+)")
                
                // Sort Menu
                    Menu {
                        Button("Filename") { sortOrder = "filename" }
                        Button("Rating") { sortOrder = "rating" }
                        Button("Color Tag") { sortOrder = "colorTag" }
                        Button("Date") { sortOrder = "date" }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11))
                            .foregroundColor(.gray)
                    }
                .menuStyle(BorderlessButtonMenuStyle())
                .frame(width: 24)
                
                // Grouping Menu - Hide if narrow
                if geometry.size.width > 450 {
                    Menu {
                        Button("None") { groupingMode = "none" }
                        Button("By Date") { groupingMode = "date" }
                        Button("By Similarity") { groupingMode = "similarity" }
                    } label: {
                        Label("Group", systemImage: "rectangle.3.group")
                            .font(.system(size: 11))
                    }
                    .menuStyle(BorderlessButtonMenuStyle())
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
        }
        .frame(height: 32)
        .background(CaptureOneTheme.Colors.panelBackground)
    }

    private func modeIcon(_ mode: Int) -> String {
        switch mode {
        case 0: return "square.grid.3x3.fill"
        case 1: return "rectangle.grid.1x2.fill"
        default: return "list.bullet"
        }
    }
    
    private var browserFooter: some View {
        HStack {
            if let selected = selectedVariant,
               let index = orderedImages.firstIndex(where: { $0.primaryVariant?.variantUUID == selected.variantUUID }) {
                Text("\(index + 1) of \(orderedImages.count)")
            } else {
                Text("\(orderedImages.count) images")
            }
            Spacer()
        }
        .font(.system(size: 10))
        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(CaptureOneTheme.Colors.browserBackground)
    }

    // MARK: - Helpers
    private func refreshBrowserState() {
        interactor.updateDataSource(with: orderedImages)
        if groupingMode == "similarity" {
            let urls = orderedImages.map { URL(fileURLWithPath: $0.path) }
            groupingAI.performGrouping(urls: urls)
        } else {
            groupingAI.cancelGrouping()
        }
    }

    private func groupByDate(images: [ImageBase]) -> [BrowserSection] {
        let calendar = Calendar.current
        var sections: [BrowserSection] = []
        var buckets: [Date: [ImageBase]] = [:]
        var order: [Date] = []
        var undated: [ImageBase] = []

        for image in images {
            guard let date = image.captureDate else {
                undated.append(image)
                continue
            }
            let start = calendar.startOfDay(for: date)
            if buckets[start] == nil {
                buckets[start] = []
                order.append(start)
            }
            buckets[start, default: []].append(image)
        }

        order.sort(by: >)
        for day in order {
            let title = dateGroupTitle(for: day, calendar: calendar)
            sections.append(BrowserSection(title: title, images: buckets[day] ?? []))
        }

        if !undated.isEmpty {
            sections.append(BrowserSection(title: "Unknown Date", images: undated))
        }

        return sections
    }

    private func dateGroupTitle(for day: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: day)
    }

    private func groupBySimilarity(images: [ImageBase]) -> [BrowserSection] {
        guard !groupingAI.groups.isEmpty else {
            return [BrowserSection(title: "Grouping…", images: images)]
        }

        let lookup = Dictionary(uniqueKeysWithValues: images.map { ($0.path, $0) })
        return groupingAI.groups.map { group in
            let mapped = group.urls.compactMap { lookup[$0.path] }
            return BrowserSection(title: group.name, images: mapped)
        }
    }

    private func groupedGridView(sections: [BrowserSection]) -> some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(sections) { section in
                        if !section.title.isEmpty {
                            Text(section.title)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.gray)
                                .padding(.horizontal, geometry.size.width > 300 ? 20 : 10)
                        }
                        LazyVGrid(columns: groupedColumns(for: geometry.size.width), spacing: 25) {
                            ForEach(section.images, id: \.imageUUID) { image in
                                let isSelected = interactor.selectedVariants.contains(image.primaryVariant?.variantUUID ?? "")
                                let isPrimary = selectedVariant?.variantUUID == image.primaryVariant?.variantUUID

                                COImageBrowserCell(
                                    image: image,
                                    interactor: interactor,
                                    isSelected: isSelected,
                                    isPrimary: isPrimary,
                                    size: CGFloat(zoomStore.thumbnailSize),
                                    showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                                    useFullWidth: true,
                                    onTap: { handleGroupedTap(on: image) }
                                )
                            }
                        }
                        .padding(geometry.size.width > 300 ? 20 : 10)
                    }
                }
            }
        }
    }

    private func groupedFilmstripView(sections: [BrowserSection]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(sections) { section in
                    if !section.title.isEmpty {
                        Text(section.title)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.gray)
                            .padding(.horizontal, 12)
                    }
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(spacing: 15) {
                            ForEach(section.images, id: \.imageUUID) { image in
                                let isSelected = interactor.selectedVariants.contains(image.primaryVariant?.variantUUID ?? "")
                                let isPrimary = selectedVariant?.variantUUID == image.primaryVariant?.variantUUID

                                COImageBrowserCell(
                                    image: image,
                                    interactor: interactor,
                                    isSelected: isSelected,
                                    isPrimary: isPrimary,
                                    size: CGFloat(zoomStore.thumbnailSize),
                                    showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                                    onTap: {
                                        guard let variant = image.primaryVariant else { return }
                                        interactor.select(variant: variant, isMultiSelect: false, isRangeSelect: false)
                                        selectedVariant = variant
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func groupedColumns(for width: CGFloat) -> [GridItem] {
        let spacing: CGFloat = 15
        let padding: CGFloat = width > 300 ? 20 : 10
        let availableWidth = width - (padding * 2)
        let itemSize = CGFloat(zoomStore.thumbnailSize)
        let count = max(1, Int(floor((availableWidth + spacing) / (itemSize + spacing))))
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }

    private func handleGroupedTap(on image: ImageBase) {
        guard let variant = image.primaryVariant else { return }
        interactor.select(
            variant: variant,
            isMultiSelect: NSEvent.modifierFlags.contains(.command),
            isRangeSelect: NSEvent.modifierFlags.contains(.shift)
        )
        selectedVariant = variant
    }
}

@ViewBuilder
func colorSquare(for tag: VariantBase.ColorTag, size: CGFloat = 8) -> some View {
    let color = colorForTag(tag)
    if tag == .none {
        RoundedRectangle(cornerRadius: 1.5)
            .stroke(Color.white.opacity(0.3), lineWidth: 0.8)
            .frame(width: size, height: size)
    } else {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(color)
            .frame(width: size, height: size)
    }
}

func colorForTag(_ tag: VariantBase.ColorTag) -> Color {
    switch tag {
    case .none: return .clear
    case .red: return .red
    case .orange: return .orange
    case .yellow: return .yellow
    case .green: return .green
    case .blue: return .blue
    case .purple: return .purple
    case .pink: return .pink
    }
}

// MARK: - Grid View
struct COBrowserGridView: View {
    let images: [ImageBase]
    @Binding var selectedVariant: VariantBase?
    @ObservedObject var interactor: ImageBrowserInteractor
    @ObservedObject var zoomStore: ImageBrowserZoomLevelStore
    @ObservedObject var workspaceManager = COWorkspaceManager.shared
    
    private func columns(for width: CGFloat) -> [GridItem] {
        let spacing: CGFloat = 15
        let padding: CGFloat = width > 300 ? 20 : 10
        let availableWidth = width - (padding * 2)
        
        let itemSize = CGFloat(zoomStore.thumbnailSize)
        let columnCount = max(1, Int(floor((availableWidth + spacing) / (itemSize + spacing))))
        
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: columnCount)
    }
    
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVGrid(columns: columns(for: geometry.size.width), spacing: 25) {
                    ForEach(images, id: \.imageUUID) { image in
                        let isSelected = interactor.selectedVariants.contains(image.primaryVariant?.variantUUID ?? "")
                        let isPrimary = selectedVariant?.variantUUID == image.primaryVariant?.variantUUID
                        
                        COImageBrowserCell(
                            image: image,
                            interactor: interactor,
                            isSelected: isSelected,
                            isPrimary: isPrimary,
                            size: CGFloat(zoomStore.thumbnailSize),
                            showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                            useFullWidth: true,
                            onTap: { handleTap(on: image) }
                        )
                    }
                }
                .padding(geometry.size.width > 300 ? 20 : 10)
            }
        }
    }
    
    private func handleTap(on image: ImageBase) {
        guard let variant = image.primaryVariant else { return }
        let isCmdPressed = NSEvent.modifierFlags.contains(.command)
        let isShiftPressed = NSEvent.modifierFlags.contains(.shift)
        interactor.select(variant: variant, isMultiSelect: isCmdPressed, isRangeSelect: isShiftPressed)
        selectedVariant = variant
    }
}

// MARK: - Filmstrip View
struct COBrowserFilmstripView: View {
    let images: [ImageBase]
    @Binding var selectedVariant: VariantBase?
    @ObservedObject var interactor: ImageBrowserInteractor
    @ObservedObject var zoomStore: ImageBrowserZoomLevelStore
    @ObservedObject var workspaceManager = COWorkspaceManager.shared
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 15) {
                ForEach(images, id: \.imageUUID) { image in
                    let isSelected = interactor.selectedVariants.contains(image.primaryVariant?.variantUUID ?? "")
                    let isPrimary = selectedVariant?.variantUUID == image.primaryVariant?.variantUUID
                    
                    COImageBrowserCell(
                        image: image,
                        interactor: interactor,
                        isSelected: isSelected,
                        isPrimary: isPrimary,
                        size: CGFloat(zoomStore.thumbnailSize),
                        showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                        onTap: {
                            guard let variant = image.primaryVariant else { return }
                            interactor.select(
                                variant: variant,
                                isMultiSelect: NSEvent.modifierFlags.contains(.command),
                                isRangeSelect: NSEvent.modifierFlags.contains(.shift)
                            )
                            selectedVariant = variant
                        }
                    )
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
        }
        .frame(maxHeight: CGFloat(zoomStore.thumbnailSize) + 40)
    }
}

// MARK: - List View
struct COBrowserListView: View {
    let images: [ImageBase]
    @Binding var selectedVariant: VariantBase?
    @ObservedObject var interactor: ImageBrowserInteractor
    
    @State private var editingImageID: String? = nil
    @State private var editedName: String = ""
    @State private var pickingColorImageID: String? = nil

    var body: some View {
        Table(images, selection: Binding(
            get: {
                Set(images.filter { image in
                    image.variants.contains { interactor.selectedVariants.contains($0.variantUUID) }
                }.map(\.imageUUID))
            },
            set: { selectedImages in
                interactor.selectImages(selectedImages, from: images)
                selectedVariant = images.first {
                    selectedImages.contains($0.imageUUID)
                }?.primaryVariant
            }
        )) {
            TableColumn("Name") { image in
                COBrowserListNameCell(
                    image: image,
                    images: images,
                    interactor: interactor,
                    isEditing: editingImageID == image.imageUUID,
                    editedName: $editedName,
                    pickingColorImageID: $pickingColorImageID,
                    onStartEditing: {
                        editedName = image.displayName
                        editingImageID = image.imageUUID
                    },
                    onCommitEditing: {
                        do {
                            try image.renameFile(to: editedName)
                        } catch {
                            AppCommandCenter.shared.notice = AppNotice(
                                title: "Rename Failed", message: error.localizedDescription
                            )
                        }
                        editingImageID = nil
                    }
                )
            }
            TableColumn("Rating") { image in
                COBrowserListRatingCell(variant: image.primaryVariant)
            }
            TableColumn("Color") { image in
                COBrowserListColorCell(
                    variant: image.primaryVariant,
                    isPicking: pickingColorImageID == image.imageUUID,
                    onTogglePicking: { pickingColorImageID = (pickingColorImageID == image.imageUUID ? nil : image.imageUUID) }
                )
            }
            TableColumn("Type") { image in
                Text(isRaw(image.path) ? "RAW" : "JPEG")
                    .font(.system(size: 10, design: .monospaced))
            }
        }
        .tableStyle(.inset)
        .font(.system(size: 11))
    }
    
    private func isRaw(_ path: String) -> Bool {
        let ext = path.lowercased()
        let rawExts = ["arw", "cr2", "cr3", "nef", "nrw", "orf", "raf", "rw2", "pef", "dng", "iiq"]
        return rawExts.contains { ext.hasSuffix($0) }
    }
}

// MARK: - List View Subviews (for observation)

struct COBrowserListNameCell: View {
    @ObservedObject var image: ImageBase
    let images: [ImageBase]
    @ObservedObject var interactor: ImageBrowserInteractor
    let isEditing: Bool
    @Binding var editedName: String
    @Binding var pickingColorImageID: String?
    let onStartEditing: () -> Void
    let onCommitEditing: () -> Void
    @State private var showingDeleteConfirmation = false
    @State private var pendingDeleteVariants: [VariantBase] = []

    private var actionVariants: [VariantBase] {
        interactor.actionVariants(for: image, in: images)
    }
    
    var body: some View {
        HStack(spacing: 6) {
            if isEditing {
                TextField("", text: $editedName, onCommit: onCommitEditing)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
            } else {
                Text(image.displayName)
                    .onTapGesture(count: 2) { onStartEditing() }
            }
            
            Spacer()
            
            if let variant = image.primaryVariant {
                COBrowserColorSquareButton(variant: variant, pickingColorImageID: $pickingColorImageID, imageUUID: image.imageUUID)
            }
        }
        .onDrag {
            if let variant = image.primaryVariant {
                return NSItemProvider(object: variant.variantUUID as NSString)
            }
            return NSItemProvider()
        }
        .contextMenu {
            Button("Rename", action: onStartEditing)
            if let variant = image.primaryVariant {
                Divider()
                // Undoable since the document-undo port: each trash/restore registers
                // exactly one inverse group on the document's undo manager
                // (CODocumentUndoManager, measured at POSessionImageDeletionController
                // 0x22fabc/0x230c84), so one undo reverts the whole operation.
                if image.isTrashed {
                    Button("Restore from Trash") {
                        AppCommandCenter.shared.restoreFromTrash(variant)
                    }
                    Button("Delete from Disk...", role: .destructive) {
                        pendingDeleteVariants = actionVariants
                        showingDeleteConfirmation = true
                    }
                } else {
                    Button(actionVariants.count > 1 ? "Move \(actionVariants.count) to Trash" : "Move to Trash") {
                        AppCommandCenter.shared.moveToTrash(actionVariants)
                    }
                }
            }
        }
        .confirmationDialog("Delete from Disk?", isPresented: $showingDeleteConfirmation,
                            titleVisibility: .visible) {
            Button("Delete from Disk", role: .destructive) {
                AppCommandCenter.shared.deletePermanently(pendingDeleteVariants)
                pendingDeleteVariants = []
            }
        } message: {
            Text("This permanently deletes \(pendingDeleteVariants.count) original(s) and their adjacent sidecars.")
        }
    }
}

struct COBrowserListRatingCell: View {
    @ObservedObject var variant: VariantBase
    
    init?(variant: VariantBase?) {
        guard let variant = variant else { return nil }
        self.variant = variant
    }
    
    var body: some View {
        Text("\(variant.rating) ★")
            .foregroundColor(.yellow)
    }
}

struct COBrowserListColorCell: View {
    @ObservedObject var variant: VariantBase
    let isPicking: Bool
    let onTogglePicking: () -> Void
    
    init?(variant: VariantBase?) {
        guard let variant = variant else { return nil }
        self.variant = variant
        self.isPicking = false
        self.onTogglePicking = {}
    }

    init?(variant: VariantBase?, isPicking: Bool, onTogglePicking: @escaping () -> Void) {
        guard let variant = variant else { return nil }
        self.variant = variant
        self.isPicking = isPicking
        self.onTogglePicking = onTogglePicking
    }
    
    var body: some View {
        Button(action: onTogglePicking) {
            Circle().fill(colorForTag(variant.colorTag))
                .frame(width: 10, height: 10)
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(
            get: { isPicking },
            set: { if !$0 { onTogglePicking() } }
        )) {
            POColorTagPicker(selectedTag: Binding(
                get: { variant.colorTag },
                set: { newValue in
                    withAnimation {
                        variant.colorTag = newValue
                    }
                    onTogglePicking() 
                }
            ))
            .padding(8)
        }
    }
}

struct COBrowserColorSquareButton: View {
    @ObservedObject var variant: VariantBase
    @Binding var pickingColorImageID: String?
    let imageUUID: String
    
    var body: some View {
        Button(action: { pickingColorImageID = imageUUID }) {
            colorSquare(for: variant.colorTag, size: 10)
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(
            get: { pickingColorImageID == imageUUID },
            set: { if !$0 { pickingColorImageID = nil } }
        )) {
            POColorTagPicker(selectedTag: Binding(
                get: { variant.colorTag },
                set: { newValue in
                    withAnimation {
                        variant.colorTag = newValue
                    }
                    pickingColorImageID = nil 
                }
            ))
            .padding(8)
        }
    }
}

/// Reconstructed high-fidelity Browser Cell (UI-005).
public struct COImageBrowserCell: View {
    @ObservedObject var image: ImageBase
    @ObservedObject var interactor: ImageBrowserInteractor
    let isSelected: Bool
    let isPrimary: Bool
    let size: CGFloat
    let showLabel: Bool
    var useFullWidth: Bool = false
    var onTap: (() -> Void)? = nil
    
    @State private var thumbnail: NSImage?
    @State private var isEditingName = false
    @State private var editedName = ""
    @State private var showingColorPicker = false
    @State private var showingDeleteConfirmation = false
    @State private var pendingDeleteVariants: [VariantBase] = []

    private var actionVariants: [VariantBase] {
        interactor.actionVariants(for: image, in: AppCommandCenter.shared.browser.dataSource)
    }
    
    public var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .center) {
                // 1. Selection & Background
                Rectangle()
                    .fill(isPrimary ? CaptureOneTheme.Colors.activeHighlight.opacity(0.1) : (isSelected ? Color.white.opacity(0.05) : CaptureOneTheme.Colors.histogramBackground))
                    .aspectRatio(1.0, contentMode: .fit)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(isPrimary ? CaptureOneTheme.Colors.activeHighlight : (isSelected ? Color.white.opacity(0.4) : Color.white.opacity(0.1)), 
                                    lineWidth: isPrimary ? 2.5 : (isSelected ? 1.5 : 0.5))
                    )
                
                // 2. High-Quality Thumbnail
                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(isPrimary ? 6 : 4)
                        .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
                } else {
                    ProgressView().scaleEffect(0.6)
                }
                
                // 3. Overlays
                if let variant = image.primaryVariant {
                    BrowserOverlayView(variant: variant, image: image)
                } else {
                    BrowserOverlayView(variant: nil, image: image)
                }
                
                // 4. Focus peaking uses the same threshold and color as the Viewer.
                if AppCommandCenter.shared.showFocusMask, let thumbnail {
                    FocusMaskOverlay(image: thumbnail)
                        .padding(isPrimary ? 6 : 4)
                        .blendMode(.screen)
                }
            }
            .frame(maxWidth: useFullWidth ? .infinity : size)
            .aspectRatio(1.0, contentMode: .fit)
            .onTapGesture { onTap?() } // Thumbnail area tap
            .onDrag {
                if let variant = image.primaryVariant {
                    return NSItemProvider(object: variant.variantUUID as NSString)
                }
                return NSItemProvider()
            }
            
            if showLabel {
                if let variant = image.primaryVariant {
                    COImageBrowserCellFooter(
                        image: image,
                        variant: variant,
                        isPrimary: isPrimary,
                        size: size,
                        useFullWidth: useFullWidth,
                        isEditingName: $isEditingName,
                        editedName: $editedName,
                        showingColorPicker: $showingColorPicker,
                        onTap: onTap
                    )
                } else {
                    Text(image.displayName)
                        .font(.system(size: 10))
                        .foregroundColor(.gray)
                }
            }
        }
        .onAppear { loadThumbnail() }
        .onChange(of: image.path) { _ in loadThumbnail() }
        .contextMenu {
            Button("Rename") {
                editedName = image.displayName
                isEditingName = true
            }
            Button("Batch Rename...") {
                let commands = AppCommandCenter.shared
                commands.updateSelectedVariantsForBatchRename(actionVariants)
                commands.presentBatchRename()
            }
            if let variant = image.primaryVariant {
                Divider()
                if image.isTrashed {
                    Button("Restore from Trash") {
                        AppCommandCenter.shared.restoreFromTrash(variant)
                    }
                    Button("Delete from Disk...", role: .destructive) {
                        pendingDeleteVariants = actionVariants
                        showingDeleteConfirmation = true
                    }
                } else {
                    Button(actionVariants.count > 1 ? "Move \(actionVariants.count) to Trash" : "Move to Trash") {
                        AppCommandCenter.shared.moveToTrash(actionVariants)
                    }
                }
            }
            Divider()
            Button("Create LCC Profile") {
                AdjustmentToolController.shared.createLCCProfile()
            }
        }
        .confirmationDialog("Delete from Disk?", isPresented: $showingDeleteConfirmation,
                            titleVisibility: .visible) {
            Button("Delete from Disk", role: .destructive) {
                AppCommandCenter.shared.deletePermanently(pendingDeleteVariants)
                pendingDeleteVariants = []
            }
        } message: {
            Text("This permanently deletes \(pendingDeleteVariants.count) original(s) and their adjacent sidecars.")
        }
    }
    
    private func loadThumbnail() {
        ThumbnailManager.shared.requestThumbnail(for: image.path, size: CGSize(width: 512, height: 512)) { thumb in
            self.thumbnail = thumb
        }
    }
}

struct COImageBrowserCellFooter: View {
    @ObservedObject var image: ImageBase
    @ObservedObject var variant: VariantBase
    let isPrimary: Bool
    let size: CGFloat
    let useFullWidth: Bool
    @Binding var isEditingName: Bool
    @Binding var editedName: String
    @Binding var showingColorPicker: Bool
    var onTap: (() -> Void)?
    private static let metadataDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if isEditingName {
                    TextField("", text: $editedName, onCommit: {
                        do {
                            try image.renameFile(to: editedName)
                        } catch {
                            AppCommandCenter.shared.notice = AppNotice(
                                title: "Rename Failed", message: error.localizedDescription
                            )
                        }
                        isEditingName = false
                    })
                    .textFieldStyle(.plain)
                    .font(.system(size: 10))
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.white)
                    .background(Color.blue.opacity(0.3))
                    .frame(maxWidth: useFullWidth ? .infinity : size)
                } else {
                    Text(image.displayName)
                        .font(.system(size: 10, weight: isPrimary ? .bold : .regular))
                        .foregroundColor(isPrimary ? .white : CaptureOneTheme.Colors.textSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: useFullWidth ? .infinity : size)
                        .onTapGesture(count: 2) {
                            editedName = image.displayName
                            isEditingName = true
                        }
                        .onTapGesture(count: 1) { onTap?() }
                }
                
                Spacer(minLength: 0)
                
                Button(action: { showingColorPicker = true }) {
                    colorSquare(for: variant.colorTag)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showingColorPicker) {
                    POColorTagPicker(selectedTag: Binding(
                        get: { variant.colorTag },
                        set: { newValue in
                            withAnimation {
                                variant.colorTag = newValue
                            }
                            showingColorPicker = false 
                        }
                    ))
                    .padding(8)
                }
            }
            
            if !isEditingName, let metadataLine {
                Text(metadataLine)
                    .font(.system(size: 9))
                    .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: useFullWidth ? .infinity : size, alignment: .leading)
            }
        }
        .frame(maxWidth: useFullWidth ? .infinity : size, alignment: .leading)
    }

    private var metadataLine: String? {
        var parts: [String] = []
        if let date = image.captureDate {
            parts.append(Self.metadataDateFormatter.string(from: date))
        }
        if image.iso > 0 {
            parts.append("ISO \(image.iso)")
        }
        if image.aperture > 0 {
            parts.append("f/\(String(format: "%.1f", image.aperture))")
        }
        if image.shutter > 0 {
            parts.append(formatShutter(image.shutter))
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " • ")
    }
    
    private func formatShutter(_ val: Double) -> String {
        if val >= 1.0 {
            return "\(Int(val))s"
        } else if val > 0 {
            return "1/\(Int(1.0/val))s"
        }
        return "-"
    }
}
