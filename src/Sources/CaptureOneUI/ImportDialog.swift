import SwiftUI
import AppKit
import AppCoreShared
import ImageCore

/// Reconstructed high-fidelity Import Dialog (CORE-007 / UI-008).
/// Based on disassembly of ImporterWindowController.
public struct ImportDialog: View {
    @ObservedObject var importer: POImporter
    @Environment(\.dismiss) private var dismiss
    
    public init(importer: POImporter) {
        self.importer = importer
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            // Main Content Area
            HStack(spacing: 0) {
                // Sidebar: Settings
                ImportSettingsSidebar(importer: importer)
                    .frame(width: 260)
                    .background(CaptureOneTheme.Colors.panelBackground)
                
                Divider().background(Color.black)
                
                // Source Browser Tree
                ImportSourceBrowser(importer: importer)
                    .frame(width: 200)
                    .background(CaptureOneTheme.Colors.applicationBackground)
                
                Divider().background(Color.black)
                
                // Main: Browser Grid + File Info
                VStack(spacing: 0) {
                    ImportGridView(importer: importer)
                        .background(CaptureOneTheme.Colors.browserBackground)
                    
                    Divider().background(Color.black)
                    
                    // File info strip
                    ImportFileInfoStrip(importer: importer)
                }
            }
            
            Divider().background(Color.black)
            
            // Bottom Bar: Actions
            ImportBottomBar(importer: importer)
        }
        .frame(minWidth: 1000, minHeight: 650)
        .foregroundColor(.white)
    }
}

/// Sidebar for Import settings.
struct ImportSettingsSidebar: View {
    @ObservedObject var importer: POImporter
    @ObservedObject private var styleManager = COStyleManager.shared
    
    var body: some View {
        ScrollView {
            VStack(spacing: 1) {
                // Import From (Source)
                COToolSection("Import From", toolID: "ImportFrom") {
                    VStack(alignment: .leading, spacing: 10) {
                        Button(action: {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.allowsMultipleSelection = false
                            panel.prompt = "Choose"
                            if panel.runModal() == .OK, let url = panel.url {
                                importer.scanSource(url: url)
                            }
                        }) {
                            HStack {
                                Image(systemName: "folder")
                                Text("Select Folder...")
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .font(.system(size: 11))
                            .padding(8)
                            .background(Color.white.opacity(0.05))
                            .cornerRadius(4)
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        Toggle("Include Subfolders", isOn: $importer.settings.includeSubfolders)
                            .font(.system(size: 11))
                            .onChange(of: importer.settings.includeSubfolders) { _ in
                                importer.rescanSource()
                            }
                    }
                }
                
                // Destination
                COToolSection("Import To", toolID: "ImportTo") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("", selection: $importer.settings.destinationFolderType) {
                            Text("Current Location").tag(ImportSettings.DestinationFolderType.currentLocation)
                            Text("Inside Catalog").tag(ImportSettings.DestinationFolderType.insideCatalog)
                            Text("Choose Folder...").tag(ImportSettings.DestinationFolderType.customFolder)
                        }
                        .pickerStyle(MenuPickerStyle())
                        .font(.system(size: 11))
                        
                        if importer.settings.destinationFolderType == .customFolder {
                            HStack(spacing: 6) {
                                TextField("Destination", text: $importer.settings.destinationCustomPath)
                                    .textFieldStyle(PlainTextFieldStyle())
                                    .padding(4)
                                    .background(Color.black.opacity(0.2))
                                Button("Choose") {
                                    let panel = NSOpenPanel()
                                    panel.canChooseDirectories = true
                                    panel.canChooseFiles = false
                                    panel.allowsMultipleSelection = false
                                    panel.prompt = "Choose"
                                    if panel.runModal() == .OK, let url = panel.url {
                                        importer.settings.destinationCustomPath = url.path
                                    }
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                        
                        TextField("Subfolder Tokens", text: $importer.settings.destinationSubfolderTokens)
                            .textFieldStyle(PlainTextFieldStyle())
                            .padding(4)
                            .background(Color.black.opacity(0.2))
                    }
                }
                
                // Naming
                COToolSection("Naming", toolID: "ImportNaming") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Format", text: $importer.settings.namingFormat)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .font(.system(size: 11))
                        
                        Text("Example: \(importer.settings.namingFormat)")
                            .font(.system(size: 10))
                            .foregroundColor(.gray)
                        
                        Picker("Duplicate Handling", selection: $importer.settings.duplicateHandling) {
                            ForEach(ImportSettings.DuplicateHandling.allCases) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .pickerStyle(MenuPickerStyle())
                        .font(.system(size: 11))
                    }
                }
                
                COToolSection("Styles", toolID: "ImportStyles") {
                    VStack(alignment: .leading, spacing: 8) {
                        if availableStyles.isEmpty {
                            Text("No styles available.")
                                .font(.system(size: 10))
                                .foregroundColor(.gray)
                        } else {
                            ForEach(styleSections, id: \.name) { section in
                                Text(section.name)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.gray)
                                ForEach(section.styles, id: \.id) { style in
                                    Toggle(style.name, isOn: Binding(
                                        get: { importer.settings.styleUUIDs.contains(style.id) },
                                        set: { enabled in
                                            if enabled {
                                                importer.settings.styleUUIDs.append(style.id)
                                            } else {
                                                importer.settings.styleUUIDs.removeAll { $0 == style.id }
                                            }
                                        }
                                    ))
                                    .font(.system(size: 11))
                                    .toggleStyle(CheckboxToggleStyle())
                                }
                            }
                            
                            Button("Clear Styles") {
                                importer.settings.styleUUIDs.removeAll()
                            }
                            .buttonStyle(PlainButtonStyle())
                            .font(.system(size: 10))
                            .foregroundColor(.gray)
                        }
                    }
                }
                
                COToolSection("Smart Adjustments", toolID: "ImportSmartAdjustments") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Apply Smart Adjustments", isOn: $importer.settings.smartAdjustmentsEnabled)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                            .onChange(of: importer.settings.smartAdjustmentsEnabled) { enabled in
                                if enabled {
                                    importer.settings.smartReferenceVariantUUID = COSmartAdjustmentManager.shared.referenceVariantID
                                } else {
                                    importer.settings.smartReferenceVariantUUID = nil
                                }
                            }
                        
                        HStack(spacing: 6) {
                            let refID = COSmartAdjustmentManager.shared.referenceVariantID
                            if let refID {
                                Text("Reference: \(refID)")
                                    .font(.system(size: 9))
                                    .foregroundColor(.gray)
                            } else {
                                Text("No smart reference set.")
                                    .font(.system(size: 9))
                                    .foregroundColor(.gray)
                            }
                            Spacer()
                            Button("Use Current Reference") {
                                importer.settings.smartReferenceVariantUUID = COSmartAdjustmentManager.shared.referenceVariantID
                                importer.settings.smartAdjustmentsEnabled = importer.settings.smartReferenceVariantUUID != nil
                            }
                            .buttonStyle(PlainButtonStyle())
                            .font(.system(size: 9))
                            Button("Clear") {
                                importer.settings.smartReferenceVariantUUID = nil
                                importer.settings.smartAdjustmentsEnabled = false
                            }
                            .buttonStyle(PlainButtonStyle())
                            .font(.system(size: 9))
                        }
                        
                        Toggle("Exposure", isOn: $importer.settings.smartExposureEnabled)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                            .disabled(!importer.settings.smartAdjustmentsEnabled)
                        Toggle("White Balance", isOn: $importer.settings.smartWhiteBalanceEnabled)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                            .disabled(!importer.settings.smartAdjustmentsEnabled)
                    }
                }

                COToolSection("Adjustments", toolID: "ImportAdjustments") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Stacking Order", selection: $importer.settings.adjustmentsStackingOrder) {
                            ForEach(ImportSettings.AdjustmentsStackingOrder.allCases) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .pickerStyle(MenuPickerStyle())
                        .font(.system(size: 11))

                        HStack(spacing: 6) {
                            Text("Opacity")
                                .font(.system(size: 11))
                            Slider(value: $importer.settings.adjustmentsOpacity, in: 0...100, step: 1)
                                .frame(width: 110)
                            Text("\(Int(importer.settings.adjustmentsOpacity))%")
                                .font(.system(size: 10))
                                .foregroundColor(.gray)
                        }

                        Divider().background(Color.white.opacity(0.05))

                        Text("Metadata Scope")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.gray)

                        Toggle("Ratings", isOn: $importer.settings.adjustmentsMetadataScope.includeRatings)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                        Toggle("Color Tags", isOn: $importer.settings.adjustmentsMetadataScope.includeColorTags)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                        Toggle("Keywords", isOn: $importer.settings.adjustmentsMetadataScope.includeKeywords)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                        Toggle("Caption", isOn: $importer.settings.adjustmentsMetadataScope.includeCaption)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                        Toggle("Copyright", isOn: $importer.settings.adjustmentsMetadataScope.includeCopyright)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                        Toggle("Location", isOn: $importer.settings.adjustmentsMetadataScope.includeLocation)
                            .font(.system(size: 11))
                            .toggleStyle(CheckboxToggleStyle())
                    }
                }
                
                // Metadata
                COToolSection("Metadata", toolID: "ImportMetadata") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Job Name", text: $importer.settings.metadata.jobName)
                            .textFieldStyle(PlainTextFieldStyle())
                            .padding(4)
                            .background(Color.black.opacity(0.2))
                        
                        TextField("Copyright", text: $importer.settings.metadata.copyright)
                            .textFieldStyle(PlainTextFieldStyle())
                            .padding(4)
                            .background(Color.black.opacity(0.2))
                    }
                    .font(.system(size: 11))
                }
                
                // EIP Handling (CORE-006)
                COToolSection("Options", toolID: "ImportOptions") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Pack as EIP", isOn: $importer.settings.alwaysPackAsEIP)
                            .font(.system(size: 11))
                        Toggle("Unpack EIP", isOn: $importer.settings.alwaysUnpackEIP)
                            .font(.system(size: 11))
                        
                        Divider().background(Color.white.opacity(0.05))
                        
                        Toggle("Include RAW", isOn: $importer.settings.includeRAW)
                            .font(.system(size: 11))
                        Toggle("Include JPEG", isOn: $importer.settings.includeJPEG)
                            .font(.system(size: 11))
                        Toggle("Include TIFF", isOn: $importer.settings.includeTIFF)
                            .font(.system(size: 11))
                        Toggle("Include Photoshop Files", isOn: $importer.settings.includePhotoshop)
                            .font(.system(size: 11))
                        Toggle("Include Video", isOn: $importer.settings.includeVideo)
                            .font(.system(size: 11))
                        .onChange(of: importer.settings.includeRAW) { _ in importer.rescanSource() }
                        .onChange(of: importer.settings.includeJPEG) { _ in importer.rescanSource() }
                        .onChange(of: importer.settings.includeTIFF) { _ in importer.rescanSource() }
                        .onChange(of: importer.settings.includePhotoshop) { _ in importer.rescanSource() }
                        .onChange(of: importer.settings.includeVideo) { _ in importer.rescanSource() }
                        
                        Divider().background(Color.white.opacity(0.05))
                        
                        Toggle("Eject on Completion", isOn: $importer.settings.ejectSourceOnCompletion)
                            .font(.system(size: 11))
                        Toggle("Open Cull View on Completion", isOn: $importer.settings.openCullViewOnCompletion)
                            .font(.system(size: 11))
                    }
                }
                
                COToolSection("Backup", toolID: "ImportBackup") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("", selection: $importer.settings.backupType) {
                            Text("None").tag(ImportSettings.BackupType.none)
                            Text("Choose Folder...").tag(ImportSettings.BackupType.customPath)
                        }
                        .pickerStyle(MenuPickerStyle())
                        .font(.system(size: 11))
                        
                        if importer.settings.backupType == .customPath {
                            HStack(spacing: 6) {
                                TextField("Backup Location", text: $importer.settings.backupCustomPath)
                                    .textFieldStyle(PlainTextFieldStyle())
                                    .padding(4)
                                    .background(Color.black.opacity(0.2))
                                Button("Choose") {
                                    let panel = NSOpenPanel()
                                    panel.canChooseDirectories = true
                                    panel.canChooseFiles = false
                                    panel.allowsMultipleSelection = false
                                    panel.prompt = "Choose"
                                    if panel.runModal() == .OK, let url = panel.url {
                                        importer.settings.backupCustomPath = url.path
                                    }
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                    }
                }
                
                Spacer()
            }
            .padding(10)
        }
    }
    
    private struct StyleSection: Identifiable {
        let id = UUID()
        let name: String
        let styles: [COStyle]
    }
    
    private var availableStyles: [COStyle] {
        styleSections.flatMap { $0.styles }
    }
    
    private var styleSections: [StyleSection] {
        var sections: [StyleSection] = styleManager.stylePacks.map {
            StyleSection(name: $0.name, styles: $0.styles)
        }
        if !styleManager.userCOStyles.styles.isEmpty {
            sections.append(StyleSection(name: styleManager.userCOStyles.name, styles: styleManager.userCOStyles.styles))
        }
        return sections
    }
}

/// Grid view for discovered items.
struct ImportGridView: View {
    @ObservedObject var importer: POImporter
    
    let columns = [
        GridItem(.adaptive(minimum: 120, maximum: 120), spacing: 10)
    ]
    
    @State private var lastPickedIndex: Int? = nil
    @FocusState private var isGridFocused: Bool
    
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                // Action Bar (Pick All / Unpick All)
                HStack {
                    Button("Pick All") {
                        importer.pickedState.selectAll(importer.discoveredURLs)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .font(.system(size: 11))
                    
                    Button("Unpick All") {
                        importer.pickedState.clear()
                    }
                    .buttonStyle(PlainButtonStyle())
                    .font(.system(size: 11))
                    
                    Spacer()
                    
                    Text("\(importer.pickedState.count) selected")
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                }
                .padding(10)
                .background(CaptureOneTheme.Colors.panelBackground)
                
                Divider().background(Color.black)
                
                ScrollView {
                    if importer.discoveredURLs.isEmpty {
                        VStack {
                            Spacer()
                            Text("No images found in source.")
                                .foregroundColor(.gray)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, minHeight: 400)
                    } else {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(importer.discoveredURLs, id: \.self) { url in
                                ImportThumbnailCell(
                                    url: url,
                                    pickedState: importer.pickedState,
                                    selectedURL: importer.selectedURL,
                                    onSelect: { handleSelect(url: $0, modifiers: NSEvent.modifierFlags) }
                                )
                            }
                        }
                        .padding(15)
                    }
                }
                .focusable(true)
                .focused($isGridFocused)
                .onMoveCommand { direction in
                    handleMove(direction: direction, columns: columnsCount(for: geometry.size.width))
                }
                .onAppear { isGridFocused = true }
            }
        }
    }
    
    private func columnsCount(for width: CGFloat) -> Int {
        let itemWidth: CGFloat = 120
        let spacing: CGFloat = 10
        let padding: CGFloat = 30
        let available = max(0, width - padding)
        return max(1, Int(floor((available + spacing) / (itemWidth + spacing))))
    }
    
    private func handleSelect(url: URL, modifiers: NSEvent.ModifierFlags) {
        guard let index = importer.discoveredURLs.firstIndex(of: url) else {
            importer.select(url)
            return
        }
        
        if modifiers.contains(.shift), let last = lastPickedIndex {
            let range = min(last, index)...max(last, index)
            let urls = importer.discoveredURLs[range]
            for item in urls {
                importer.pickedState.setPicked(true, for: item)
            }
        } else if modifiers.contains(.command) {
            importer.pickedState.togglePicked(for: url)
            lastPickedIndex = index
        } else {
            lastPickedIndex = index
        }
        
        importer.select(url)
    }
    
    private func handleMove(direction: MoveCommandDirection, columns: Int) {
        guard !importer.discoveredURLs.isEmpty else { return }
        let currentIndex = importer.selectedURL.flatMap { importer.discoveredURLs.firstIndex(of: $0) } ?? 0
        var nextIndex = currentIndex
        
        switch direction {
        case .left:
            nextIndex = max(0, currentIndex - 1)
        case .right:
            nextIndex = min(importer.discoveredURLs.count - 1, currentIndex + 1)
        case .up:
            nextIndex = max(0, currentIndex - columns)
        case .down:
            nextIndex = min(importer.discoveredURLs.count - 1, currentIndex + columns)
        default:
            break
        }
        
        let nextURL = importer.discoveredURLs[nextIndex]
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift), let last = lastPickedIndex {
            let range = min(last, nextIndex)...max(last, nextIndex)
            let urls = importer.discoveredURLs[range]
            for item in urls {
                importer.pickedState.setPicked(true, for: item)
            }
        }
        importer.select(nextURL)
        lastPickedIndex = nextIndex
    }
}

/// Individual thumbnail cell in the import grid.
public struct ImportThumbnailCell: View {
    public let url: URL
    @ObservedObject public var pickedState: ImporterPickedState
    public let selectedURL: URL?
    public let onSelect: (URL) -> Void
    @State private var photoshopThumbnail: NSImage?
    
    public init(url: URL, pickedState: ImporterPickedState, selectedURL: URL?, onSelect: @escaping (URL) -> Void) {
        self.url = url
        self.pickedState = pickedState
        self.selectedURL = selectedURL
        self.onSelect = onSelect
    }
    
    public var body: some View {
        VStack {
            ZStack(alignment: .topLeading) {
                Group {
                    if let image = thumbnail {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Rectangle()
                            .fill(Color.gray.opacity(0.2))
                            .overlay(Image(systemName: "photo").foregroundColor(.gray))
                    }
                }
                .aspectRatio(1.0, contentMode: .fit)
                .clipped()
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(isSelected ? CaptureOneTheme.Colors.activeHighlight : Color.clear, lineWidth: 2)
                )
                
                // Pick checkbox
                Image(systemName: pickedState.isPicked(url) ? "checkmark.square.fill" : "square")
                    .foregroundColor(pickedState.isPicked(url) ? CaptureOneTheme.Colors.activeHighlight : .white)
                    .padding(4)
                    .onTapGesture {
                        pickedState.togglePicked(for: url)
                        onSelect(url)
                    }
            }
            .onTapGesture {
                onSelect(url)
            }
            
            Text(url.lastPathComponent)
                .font(.system(size: 9))
                .lineLimit(1)
                .padding(.top, 2)
        }
        .frame(width: 120)
        .task(id: url) {
            guard PhotoshopImageDocument.matchesExtension(url) else { return }
            photoshopThumbnail = nil
            let image = await withCheckedContinuation { continuation in
                ThumbnailManager.shared.requestThumbnail(for: url.path, size: CGSize(width: 240, height: 240)) {
                    continuation.resume(returning: $0)
                }
            }
            if !Task.isCancelled { photoshopThumbnail = image }
        }
    }

    private var thumbnail: NSImage? {
        PhotoshopImageDocument.matchesExtension(url) ? photoshopThumbnail : NSImage(contentsOf: url)
    }

    private var isSelected: Bool {
        guard let selectedURL else { return false }
        return selectedURL.resolvingSymlinksInPath().standardizedFileURL
            == url.resolvingSymlinksInPath().standardizedFileURL
    }
}

/// Bottom bar actions.
public struct ImportBottomBar: View {
    @ObservedObject public var importer: POImporter
    @Environment(\.dismiss) private var dismiss
    
    public init(importer: POImporter) {
        self.importer = importer
    }
    
    public var body: some View {
        HStack {
            if case .importing(let progress) = importer.status {
                ProgressView(value: progress)
                    .progressViewStyle(LinearProgressViewStyle())
                    .frame(width: 200)
                Text("Importing...")
                    .font(.system(size: 11))
            } else if case .completed(let count) = importer.status {
                Text("Imported \(count) images.")
                    .font(.system(size: 11))
                    .foregroundColor(.green)
            } else if case .cancelled(let count) = importer.status {
                Text("Import cancelled after \(count) images.")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
            } else if case .failed(let error) = importer.status {
                Text(error.localizedDescription)
                    .font(.system(size: 11))
                    .foregroundColor(.red)
                    .lineLimit(2)
            }
            
            Spacer()
            
            Button("Cancel") {
                if case .importing = importer.status {
                    importer.cancelImport()
                } else {
                    if !COWindowManager.shared.closeImporterWindow(for: importer) { dismiss() }
                }
            }
            .buttonStyle(PlainButtonStyle())
            .padding(.horizontal, 10)
            
            Button(action: {
                importer.startImport()
            }) {
                Text("Import \(importer.pickedState.count) Images")
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(CaptureOneTheme.Colors.activeHighlight)
                    .cornerRadius(4)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(importer.pickedState.count == 0 || isImporting)
        }
        .padding(15)
        .background(CaptureOneTheme.Colors.panelBackground)
    }

    private var isImporting: Bool {
        if case .importing = importer.status { return true }
        return false
    }
}

/// Source folder browser tree for the import dialog.
/// Matches the left-side source browser from the decompiled ImporterWindowController.
public struct ImportSourceBrowser: View {
    @ObservedObject public var importer: POImporter

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("SOURCE")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.gray)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.03))

            Divider().background(CaptureOneTheme.Colors.separator)

            // Folder tree
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let sourceURL = importer.sourceURL {
                        ImportFolderRow(
                            name: sourceURL.lastPathComponent,
                            icon: "folder.fill",
                            level: 0,
                            isSelected: true,
                            onSelect: { importer.scanSource(url: sourceURL) }
                        )

                        // Show immediate subfolders if Include Subfolders is on
                        if importer.settings.includeSubfolders {
                            ForEach(subfolders(of: sourceURL), id: \.self) { sub in
                                ImportFolderRow(
                                    name: sub.lastPathComponent,
                                    icon: "folder",
                                    level: 1,
                                    isSelected: false,
                                    onSelect: { importer.scanSource(url: sub) }
                                )
                            }
                        }
                    } else {
                        Text("No source selected")
                            .font(.system(size: 10))
                            .foregroundColor(.gray)
                            .padding(10)
                    }
                }
            }
        }
    }

    private func subfolders(of url: URL) -> [URL] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .prefix(20)
            .map { $0 }
    }
}

private struct ImportFolderRow: View {
    let name: String
    let icon: String
    let level: Int
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(isSelected ? CaptureOneTheme.Colors.activeHighlight : .gray)
            Text(name)
                .font(.system(size: 11))
                .foregroundColor(isSelected ? .white : .gray)
                .lineLimit(1)
        }
        .padding(.leading, CGFloat(10 + level * 16))
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.white.opacity(0.08) : Color.clear)
        .onTapGesture { onSelect() }
    }
}

/// File info strip shown below the import grid for the selected file.
struct ImportFileInfoStrip: View {
    @ObservedObject var importer: POImporter

    var body: some View {
        HStack(spacing: 16) {
            infoItem("Total", "\(importer.discoveredURLs.count) files")
            infoItem("Selected", "\(importer.pickedState.count) files")

            Divider().frame(height: 14)

            if let sourceURL = importer.sourceURL {
                infoItem("Source", sourceURL.lastPathComponent)
            }

            Spacer()
        }
        .font(.system(size: 10))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(CaptureOneTheme.Colors.panelBackground)
    }

    private func infoItem(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label + ":").foregroundColor(.gray)
            Text(value).foregroundColor(.white)
        }
    }
}
