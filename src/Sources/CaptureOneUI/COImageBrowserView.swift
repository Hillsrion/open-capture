import SwiftUI
import AppCoreShared
import DataCore
import ImageCore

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

    var filteredItems: [BrowserItem] {
        let items = browser.items
        let filteredIDs = Set(searchManager.filter(items.map(\.variant)).map(\.variantUUID))
        return items.filter { item in
            filteredIDs.contains(item.id) && CollectionGraphLoader.matches(item.variant, in: item.image, predicate: predicate)
        }
    }

    private var orderedItems: [BrowserItem] {
        filteredItems.sorted { lhs, rhs in
            switch sortOrder {
            case "rating" where lhs.variant.rating != rhs.variant.rating:
                return lhs.variant.rating > rhs.variant.rating
            case "colorTag" where lhs.variant.colorTag != rhs.variant.colorTag:
                return lhs.variant.colorTag.rawValue > rhs.variant.colorTag.rawValue
            case "date":
                let left = lhs.image.captureDate ?? .distantPast
                let right = rhs.image.captureDate ?? .distantPast
                if left != right { return left > right }
            default:
                break
            }
            return lhs.image.displayName.lowercased() < rhs.image.displayName.lowercased()
        }
    }

    private struct BrowserSection: Identifiable {
        let title: String
        let items: [BrowserItem]
        var id: String { items.first?.id ?? title }
    }

    // TODO: Match Capture One browser grouping parity:
    // - Use full bucket taxonomy (Today/Yesterday/This Week/This Month/Older) and locale-aware labels.
    // - Support section collapsing + list-view grouping headers.
    // - Similarity grouping should honor the original AI thresholds and group naming rules.
    private var groupedSections: [BrowserSection] {
        switch groupingMode {
        case "date": return groupByDate(items: orderedItems)
        case "similarity": return groupBySimilarity(items: orderedItems, groups: groupingAI.groups)
        default: return [BrowserSection(title: "", items: orderedItems)]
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
                            items: orderedItems,
                            selectedVariant: $selectedVariant,
                            interactor: interactor,
                            zoomStore: zoomStore
                        )
                    } else {
                        groupedFilmstripView(sections: groupedSections)
                    }
                case 2: // List
                    COBrowserListView(
                        items: orderedItems,
                        selectedVariant: $selectedVariant,
                        interactor: interactor
                    )
                default: // Grid
                    if groupingMode == "none" {
                        COBrowserGridView(
                            items: orderedItems,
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
        .onChange(of: browser.items) { _ in refreshBrowserState() }
        .onChange(of: workspaceManager.activeWorkspace.chromeState.browserMode) { _ in refreshBrowserState() }
        .onReceive(groupingAI.$groups) { groups in
            if groupingMode == "similarity", workspaceManager.activeWorkspace.chromeState.browserMode != 2 {
                setVisibleItems(groupBySimilarity(items: orderedItems, groups: groups).flatMap(\.items))
            }
        }
        .onChange(of: sortOrder) { _ in refreshBrowserState() }
        .onChange(of: groupingMode) { _ in refreshBrowserState() }
        .onReceive(searchManager.$criteria) { _ in refreshBrowserState() }
        .onChange(of: predicate) { _ in refreshAfterFiltering() }
        .onReceive(NotificationCenter.default.publisher(for: .DCVariantMetadataDidChange)) { _ in
            refreshAfterFiltering()
        }
        .onReceive(NotificationCenter.default.publisher(for: .DCImageNameDidPersist)) { _ in
            refreshBrowserState()
        }
        .onChange(of: interactor.selectedVariants) { newSelection in
            commands.updateSelectedVariantsForExport(from: newSelection)
        }
        .onChange(of: selectedVariant?.variantUUID) { id in
            guard let id, !interactor.selectedVariants.contains(id),
                  let item = visibleItems.first(where: { $0.id == id }) else { return }
            interactor.select(variant: item.variant, isMultiSelect: false, isRangeSelect: false)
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
        let items = visibleItems
        return HStack {
            if let selected = selectedVariant, let index = items.firstIndex(where: { $0.id == selected.variantUUID }) {
                Text("\(index + 1) of \(items.count)")
            } else if browser.content.showsVariants {
                Text("\(items.count) variants")
            } else {
                Text("\(items.count) images")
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
    private var visibleItems: [BrowserItem] {
        if workspaceManager.activeWorkspace.chromeState.browserMode == 2 { return orderedItems }
        return groupedSections.flatMap(\.items)
    }

    private func setVisibleItems(_ items: [BrowserItem]) {
        browser.updatePresentationOrder(items)
        interactor.updateVariants(items.map(\.variant))
    }

    private func refreshAfterFiltering() {
        refreshBrowserState()
        // The Viewer and keyboard must no longer target a now-hidden item.
        let visible = browser.navigationItems
        if let current = selectedVariant {
            // Other windows and non-displayed variants can share the adjustment
            // controller. Only reselect when this browser actually hid the row.
            guard browser.items.contains(where: { $0.variant === current }),
                  !visible.contains(where: { $0.id == current.variantUUID }) else { return }
        }
        let replacement = visible.first { $0.id == interactor.primaryVariantUUID } ?? visible.first
        if let replacement, !interactor.selectedVariants.contains(replacement.id) {
            interactor.select(variant: replacement.variant, isMultiSelect: false, isRangeSelect: false)
        }
        if selectedVariant !== replacement?.variant { selectedVariant = replacement?.variant }
    }

    private func refreshBrowserState() {
        setVisibleItems(visibleItems)
        if groupingMode == "similarity", workspaceManager.activeWorkspace.chromeState.browserMode != 2 {
            var paths: Set<String> = []
            let urls = orderedItems.compactMap { item in
                paths.insert(item.image.path).inserted ? URL(fileURLWithPath: item.image.path) : nil
            }
            groupingAI.performGrouping(urls: urls)
        } else {
            groupingAI.cancelGrouping()
        }
    }

    private func groupByDate(items: [BrowserItem]) -> [BrowserSection] {
        let calendar = Calendar.current
        let buckets = Dictionary(grouping: items) { item in
            item.image.captureDate.map { calendar.startOfDay(for: $0) }
        }
        let dates = buckets.keys.compactMap { $0 }.sorted(by: >)
        var sections = dates.map { day in
            BrowserSection(title: dateGroupTitle(for: day, calendar: calendar), items: buckets[day] ?? [])
        }
        if let undated = buckets[nil] {
            sections.append(BrowserSection(title: "Unknown Date", items: undated))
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

    private func groupBySimilarity(items: [BrowserItem], groups: [COImageGroupingAI.Group]) -> [BrowserSection] {
        guard !groups.isEmpty else {
            return [BrowserSection(title: "Grouping…", items: items)]
        }
        var byPath = Dictionary(grouping: items, by: \.image.path)
        var sections = groups.compactMap { group -> BrowserSection? in
            let matches = group.urls.flatMap { byPath.removeValue(forKey: $0.path) ?? [] }
            return matches.isEmpty ? nil : BrowserSection(title: group.name, items: matches)
        }
        let remaining = items.filter { byPath[$0.image.path] != nil }
        if !remaining.isEmpty { sections.append(BrowserSection(title: "", items: remaining)) }
        return sections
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
                            ForEach(section.items) { item in
                                let isSelected = interactor.selectedVariants.contains(item.id)
                                let isPrimary = selectedVariant?.variantUUID == item.id

                                COImageBrowserCell(
                                    item: item,
                                    interactor: interactor,
                                    isSelected: isSelected,
                                    isPrimary: isPrimary,
                                    size: CGFloat(zoomStore.thumbnailSize),
                                    showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                                    useFullWidth: true,
                                    onTap: { handleGroupedTap(on: item.variant) }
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
                            ForEach(section.items) { item in
                                let isSelected = interactor.selectedVariants.contains(item.id)
                                let isPrimary = selectedVariant?.variantUUID == item.id

                                COImageBrowserCell(
                                    item: item,
                                    interactor: interactor,
                                    isSelected: isSelected,
                                    isPrimary: isPrimary,
                                    size: CGFloat(zoomStore.thumbnailSize),
                                    showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                                    onTap: { handleGroupedTap(on: item.variant) }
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

    private func handleGroupedTap(on variant: VariantBase) {
        selectedVariant = interactor.selectFromBrowser(variant, current: selectedVariant)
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
    let items: [BrowserItem]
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
                    ForEach(items) { item in
                        let isSelected = interactor.selectedVariants.contains(item.id)
                        let isPrimary = selectedVariant?.variantUUID == item.id
                        
                        COImageBrowserCell(
                            item: item,
                            interactor: interactor,
                            isSelected: isSelected,
                            isPrimary: isPrimary,
                            size: CGFloat(zoomStore.thumbnailSize),
                            showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                            useFullWidth: true,
                            onTap: { handleTap(on: item.variant) }
                        )
                    }
                }
                .padding(geometry.size.width > 300 ? 20 : 10)
            }
        }
    }
    
    private func handleTap(on variant: VariantBase) {
        selectedVariant = interactor.selectFromBrowser(variant, current: selectedVariant)
    }
}

// MARK: - Filmstrip View
struct COBrowserFilmstripView: View {
    let items: [BrowserItem]
    @Binding var selectedVariant: VariantBase?
    @ObservedObject var interactor: ImageBrowserInteractor
    @ObservedObject var zoomStore: ImageBrowserZoomLevelStore
    @ObservedObject var workspaceManager = COWorkspaceManager.shared
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 15) {
                ForEach(items) { item in
                    let isSelected = interactor.selectedVariants.contains(item.id)
                    let isPrimary = selectedVariant?.variantUUID == item.id
                    
                    COImageBrowserCell(
                        item: item,
                        interactor: interactor,
                        isSelected: isSelected,
                        isPrimary: isPrimary,
                        size: CGFloat(zoomStore.thumbnailSize),
                        showLabel: workspaceManager.activeWorkspace.chromeState.browserLabelsShown,
                        onTap: {
                            selectedVariant = interactor.selectFromBrowser(item.variant, current: selectedVariant)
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
    let items: [BrowserItem]
    @Binding var selectedVariant: VariantBase?
    @ObservedObject var interactor: ImageBrowserInteractor
    
    @State private var editingImageID: String? = nil
    @State private var editedName: String = ""
    @State private var pickingColorItemID: String? = nil

    var body: some View {
        Table(items, selection: Binding(
            get: { interactor.selectedVariants },
            set: { selectedIDs in
                selectedVariant = interactor.selectItems(selectedIDs)
            }
        )) {
            TableColumn("Name") { item in
                COBrowserListNameCell(
                    image: item.image,
                    variant: item.variant,
                    variantNumber: item.variantNumber,
                    interactor: interactor,
                    isEditing: editingImageID == item.id,
                    editedName: $editedName,
                    pickingColorItemID: $pickingColorItemID,
                    onStartEditing: {
                        editedName = item.image.displayName
                        editingImageID = item.id
                    },
                    onCommitEditing: {
                        do {
                            try item.image.renameFile(to: editedName)
                        } catch {
                            AppCommandCenter.shared.notice = AppNotice(
                                title: "Rename Failed", message: error.localizedDescription
                            )
                        }
                        editingImageID = nil
                    }
                )
            }
            TableColumn("Rating") { item in
                COBrowserListRatingCell(variant: item.variant)
            }
            TableColumn("Color") { item in
                COBrowserListColorCell(
                    variant: item.variant,
                    isPicking: pickingColorItemID == item.id,
                    onTogglePicking: { pickingColorItemID = pickingColorItemID == item.id ? nil : item.id }
                )
            }
            TableColumn("Type") { item in
                Text(isRaw(item.image.path) ? "RAW" : "JPEG")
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
    @ObservedObject var variant: VariantBase
    let variantNumber: Int?
    @ObservedObject var interactor: ImageBrowserInteractor
    let isEditing: Bool
    @Binding var editedName: String
    @Binding var pickingColorItemID: String?
    let onStartEditing: () -> Void
    let onCommitEditing: () -> Void
    @State private var showingDeleteConfirmation = false
    @State private var pendingDeleteVariants: [VariantBase] = []

    private var actionVariants: [VariantBase] {
        interactor.actionVariants(for: variant)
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
            
            if let variantNumber {
                Text("#\(variantNumber)").foregroundStyle(.secondary)
            }
            Spacer()
            COBrowserColorSquareButton(variant: variant, pickingColorItemID: $pickingColorItemID, variantID: variant.variantUUID)
        }
        .onDrag {
            NSItemProvider(object: variant.variantUUID as NSString)
        }
        .contextMenu {
            Button("Rename", action: onStartEditing)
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
        .confirmationDialog("Delete from Disk?", isPresented: $showingDeleteConfirmation,
                            titleVisibility: .visible) {
            Button("Delete from Disk", role: .destructive) {
                AppCommandCenter.shared.deletePermanently(pendingDeleteVariants)
                pendingDeleteVariants = []
            }
        } message: {
            let originals = Set(pendingDeleteVariants.compactMap { $0.image?.imageUUID }).count
            Text("This permanently deletes \(originals) original(s) and their adjacent sidecars.")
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
                        _ = AppCommandCenter.shared.editMetadata(.colorTag(newValue), on: variant)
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
    @Binding var pickingColorItemID: String?
    let variantID: String
    
    var body: some View {
        Button(action: { pickingColorItemID = variantID }) {
            colorSquare(for: variant.colorTag, size: 10)
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(
            get: { pickingColorItemID == variantID },
            set: { if !$0 { pickingColorItemID = nil } }
        )) {
            POColorTagPicker(selectedTag: Binding(
                get: { variant.colorTag },
                set: { newValue in
                    withAnimation {
                        _ = AppCommandCenter.shared.editMetadata(.colorTag(newValue), on: variant)
                    }
                    pickingColorItemID = nil
                }
            ))
            .padding(8)
        }
    }
}

/// Reconstructed high-fidelity Browser Cell (UI-005).
public struct COImageBrowserCell: View {
    @ObservedObject var image: ImageBase
    @ObservedObject var variant: VariantBase
    let variantNumber: Int?
    @ObservedObject var interactor: ImageBrowserInteractor
    let isSelected: Bool
    let isPrimary: Bool
    let size: CGFloat
    let showLabel: Bool
    var useFullWidth: Bool = false
    var onTap: (() -> Void)? = nil
    
    @ObservedObject private var commands = AppCommandCenter.shared
    @State private var thumbnail: NSImage?
    @State private var isEditingName = false
    @State private var editedName = ""
    @State private var showingColorPicker = false
    @State private var showingDeleteConfirmation = false
    @State private var pendingDeleteVariants: [VariantBase] = []

    init(item: BrowserItem, interactor: ImageBrowserInteractor, isSelected: Bool, isPrimary: Bool,
         size: CGFloat, showLabel: Bool, useFullWidth: Bool = false, onTap: (() -> Void)? = nil) {
        image = item.image
        variant = item.variant
        variantNumber = item.variantNumber
        self.interactor = interactor
        self.isSelected = isSelected
        self.isPrimary = isPrimary
        self.size = size
        self.showLabel = showLabel
        self.useFullWidth = useFullWidth
        self.onTap = onTap
    }

    private var actionVariants: [VariantBase] {
        interactor.actionVariants(for: variant)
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
                        .overlay {
                            if commands.showFocusMask {
                                BrowserFocusMask(image: image, size: thumb.size)
                            }
                        }
                        .padding(isPrimary ? 6 : 4)
                        .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
                } else {
                    ProgressView().scaleEffect(0.6)
                }
                
                // 3. Overlays
                BrowserOverlayView(variant: variant, image: image)
            }
            .frame(maxWidth: useFullWidth ? .infinity : size)
            .aspectRatio(1.0, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                if let variantNumber {
                    Text("#\(variantNumber)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                        .padding(6)
                        .accessibilityLabel("Variant \(variantNumber)")
                }
            }
            .onTapGesture { onTap?() }
            .onDrag { NSItemProvider(object: variant.variantUUID as NSString) }
            
            if showLabel {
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
            Divider()
            Button("Create LCC Profile") {
                AdjustmentToolController.shared.createLCCProfile(for: variant)
            }
            .disabled(variant.isReadOnly)
        }
        .confirmationDialog("Delete from Disk?", isPresented: $showingDeleteConfirmation,
                            titleVisibility: .visible) {
            Button("Delete from Disk", role: .destructive) {
                AppCommandCenter.shared.deletePermanently(pendingDeleteVariants)
                pendingDeleteVariants = []
            }
        } message: {
            let originals = Set(pendingDeleteVariants.compactMap { $0.image?.imageUUID }).count
            Text("This permanently deletes \(originals) original(s) and their adjacent sidecars.")
        }
    }
    
    private func loadThumbnail() {
        thumbnail = nil
        let path = image.path
        let generation = DataCoreManager.shared.databaseGeneration
        func publish(_ thumb: NSImage?) {
            guard image.path == path, DataCoreManager.shared.databaseGeneration == generation else { return }
            thumbnail = thumb
        }
        if !FileManager.default.fileExists(atPath: path), let proxy = VariantWhiteBalance.cachedProxy(for: variant) {
            let rawSize = image.size
            DispatchQueue.global(qos: .utility).async {
                let engine = RawImageEngine.shared
                let bitmap = engine.developOfflinePreview(at: proxy, rawSize: rawSize, with: IC_ProcessSettings(),
                    quality: .display, viewport: nil).flatMap { image in
                        let scale = min(1, 512 / max(image.extent.width, image.extent.height))
                        return engine.makeCGImage(from: image.transformed(by: .init(scaleX: scale, y: scale)))
                    }
                DispatchQueue.main.async { publish(bitmap.map { NSImage(cgImage: $0, size: .zero) }) }
            }
        } else {
            ThumbnailManager.shared.requestThumbnail(for: path, size: CGSize(width: 512, height: 512), completion: publish)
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
                                _ = AppCommandCenter.shared.editMetadata(.colorTag(newValue), on: variant)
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
