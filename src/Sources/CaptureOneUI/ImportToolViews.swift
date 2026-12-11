import SwiftUI
import AppCoreShared
import ImageCore
import ImageIO

// MARK: - ImporterFilters (TOOL-306)

/// Reconstructed ImporterFiltersInspectorTool.
/// Decompiled: _TtC10CaptureOne28ImporterFiltersInspectorTool
struct ImporterFiltersToolView: View {
    let config: ToolConfiguration
    @ObservedObject private var importer = AppCommandCenter.shared.importer
    @ObservedObject private var workspaceManager = COWorkspaceManager.shared

    @State private var includeRAW = true
    @State private var includeJPEG = true
    @State private var includeTIFF = true
    @State private var includePhotoshop = true
    @State private var includeVideo = false
    @State private var duplicateHandling: ImportSettings.DuplicateHandling = .skip
    @State private var isRestoring = true

    private let toolID = "ImporterFilters"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("File Type Filters")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)

            Toggle("RAW Files", isOn: $includeRAW)
                .font(.system(size: 11))
            Toggle("JPEG Files", isOn: $includeJPEG)
                .font(.system(size: 11))
            Toggle("TIFF Files", isOn: $includeTIFF)
                .font(.system(size: 11))
            Toggle("Photoshop Files (PSD, PSB)", isOn: $includePhotoshop)
                .font(.system(size: 11))
            Toggle("Video Files", isOn: $includeVideo)
                .font(.system(size: 11))

            Divider()

            HStack {
                Text("Duplicates").font(.system(size: 11)).foregroundColor(.gray)
                Spacer()
                Picker("", selection: $duplicateHandling) {
                    ForEach(ImportSettings.DuplicateHandling.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 100)
            }
        }
        .padding(10)
        .onAppear(perform: restoreState)
        .onChange(of: includeRAW) { _ in applyFilterChanges() }
        .onChange(of: includeJPEG) { _ in applyFilterChanges() }
        .onChange(of: includeTIFF) { _ in applyFilterChanges() }
        .onChange(of: includePhotoshop) { _ in applyFilterChanges() }
        .onChange(of: includeVideo) { _ in applyFilterChanges() }
        .onChange(of: duplicateHandling) { _ in applyDuplicateHandling() }
    }

    private func restoreState() {
        includeRAW = workspaceManager.toolStateValue(toolID: toolID, key: "includeRAW")
            .map { $0 == "true" } ?? importer.settings.includeRAW
        includeJPEG = workspaceManager.toolStateValue(toolID: toolID, key: "includeJPEG")
            .map { $0 == "true" } ?? importer.settings.includeJPEG
        includeTIFF = workspaceManager.toolStateValue(toolID: toolID, key: "includeTIFF")
            .map { $0 == "true" } ?? importer.settings.includeTIFF
        includePhotoshop = workspaceManager.toolStateValue(toolID: toolID, key: "includePhotoshop")
            .map { $0 == "true" } ?? importer.settings.includePhotoshop
        includeVideo = workspaceManager.toolStateValue(toolID: toolID, key: "includeVideo")
            .map { $0 == "true" } ?? importer.settings.includeVideo
        if let raw = workspaceManager.toolStateValue(toolID: toolID, key: "duplicateHandling"),
           let value = Int(raw),
           let option = ImportSettings.DuplicateHandling(rawValue: value) {
            duplicateHandling = option
        } else {
            duplicateHandling = importer.settings.duplicateHandling
        }
        syncSettings(rescan: false)
        isRestoring = false
    }

    private func applyFilterChanges() {
        guard !isRestoring else { return }
        syncSettings(rescan: true)
    }

    private func applyDuplicateHandling() {
        guard !isRestoring else { return }
        importer.settings.duplicateHandling = duplicateHandling
        workspaceManager.setToolStateValue(String(duplicateHandling.rawValue), toolID: toolID, key: "duplicateHandling")
    }

    private func syncSettings(rescan: Bool) {
        importer.settings.includeRAW = includeRAW
        importer.settings.includeJPEG = includeJPEG
        importer.settings.includeTIFF = includeTIFF
        importer.settings.includePhotoshop = includePhotoshop
        importer.settings.includeVideo = includeVideo

        workspaceManager.setToolStateValue(String(includeRAW), toolID: toolID, key: "includeRAW")
        workspaceManager.setToolStateValue(String(includeJPEG), toolID: toolID, key: "includeJPEG")
        workspaceManager.setToolStateValue(String(includeTIFF), toolID: toolID, key: "includeTIFF")
        workspaceManager.setToolStateValue(String(includePhotoshop), toolID: toolID, key: "includePhotoshop")
        workspaceManager.setToolStateValue(String(includeVideo), toolID: toolID, key: "includeVideo")

        if rescan {
            importer.rescanSource()
        }
    }
}

// MARK: - ImportFileInfo (TOOL-306)

/// Reconstructed ImportFileInfoInspectorTool.
/// Decompiled: ImportFileInfoInspectorTool (ObjC class)
struct ImportFileInfoToolView: View {
    let config: ToolConfiguration
    @ObservedObject private var importer = AppCommandCenter.shared.importer
    @State private var info = FileInfo()

    private var selectedURL: URL? {
        importer.selectedURL ?? importer.discoveredURLs.first
    }

    private var selectionKey: String {
        selectedURL?.path ?? "none"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("File Information")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)

            infoRow("File Name", info.fileName)
            infoRow("File Size", info.fileSize)
            infoRow("Dimensions", info.dimensions)
            infoRow("Camera", info.camera)
            infoRow("Date Taken", info.dateTaken)
            infoRow("Format", info.format)
        }
        .padding(10)
        .onAppear(perform: updateInfo)
        .onChange(of: selectionKey) { _ in updateInfo() }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 10))
                .foregroundColor(.gray)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(.system(size: 10))
                .foregroundColor(.white)
            Spacer()
        }
    }

    private func updateInfo() {
        guard let url = selectedURL else {
            info = FileInfo()
            return
        }

        var updated = FileInfo()
        updated.fileName = url.lastPathComponent
        updated.format = url.pathExtension.uppercased().isEmpty ? "—" : url.pathExtension.uppercased()

        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attributes[.size] as? NSNumber {
            let formatter = ByteCountFormatter()
            formatter.allowedUnits = [.useKB, .useMB, .useGB]
            formatter.countStyle = .file
            updated.fileSize = formatter.string(fromByteCount: fileSize.int64Value)
        }

        if let source = OriginalImageInput.imageSource(at: url),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            if let width = properties[kCGImagePropertyPixelWidth as String] as? NSNumber,
               let height = properties[kCGImagePropertyPixelHeight as String] as? NSNumber {
                updated.dimensions = "\(width.intValue) x \(height.intValue)"
            }
            if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
               let model = tiff[kCGImagePropertyTIFFModel as String] as? String {
                updated.camera = model
            }
            if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
               let dateString = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String {
                updated.dateTaken = formattedExifDate(dateString)
            }
        }

        info = updated
    }

    private func formattedExifDate(_ dateString: String) -> String {
        let input = DateFormatter()
        input.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let output = DateFormatter()
        output.dateStyle = .medium
        output.timeStyle = .short

        if let date = input.date(from: dateString) {
            return output.string(from: date)
        }
        return dateString
    }
}

private struct FileInfo {
    var fileName: String = "—"
    var fileSize: String = "—"
    var dimensions: String = "—"
    var camera: String = "—"
    var dateTaken: String = "—"
    var format: String = "—"
}

// MARK: - FaceFocus (TOOL-306)

/// Reconstructed FaceFocusStatistics display.
/// Decompiled: _TtC10CaptureOne19FaceFocusStatistics
struct FaceFocusToolView: View {
    let config: ToolConfiguration
    @ObservedObject private var commands = AppCommandCenter.shared
    @State private var detectedFaces = 0
    @State private var totalImages = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "face.smiling")
                    .font(.system(size: 16))
                    .foregroundColor(CaptureOneTheme.Colors.activeHighlight)
                Text("Face Focus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
            }

            Text("Face detection analyzes images to identify and rank faces by sharpness.")
                .font(.system(size: 10))
                .foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Show Face Focus", isOn: $commands.showCullingFaceFocus)
                .font(.system(size: 11))

            HStack {
                Text("Faces Detected")
                    .font(.system(size: 10))
                    .foregroundColor(.gray)
                Spacer()
                Text("\(detectedFaces) / \(totalImages)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white)
            }
        }
        .padding(10)
        .onAppear(perform: refreshStats)
        .onChange(of: commands.browser.dataSource.count) { _ in refreshStats() }
    }

    private func refreshStats() {
        let images = commands.browser.dataSource
        totalImages = images.count
        detectedFaces = images.filter { image in
            guard let nsImage = image.previewImage,
                  let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return false
            }
            return COFaceDetectionService.shared.detectFace(in: cgImage) != nil
        }.count
    }
}

// MARK: - TimeBasedGrouping (TOOL-306)

/// Reconstructed TimeBasedGroupingInspectorTool.
/// Decompiled: _TtC10CaptureOne30TimeBasedGroupingInspectorTool
/// Related: TimeBasedGroupingModel, TimeBasedGroupingAlgorithm,
///          TimeBasedGroupingInteractor, TimeBasedGroupingSimilarityComparison
struct TimeBasedGroupingToolView: View {
    let config: ToolConfiguration
    @ObservedObject private var commands = AppCommandCenter.shared
    @ObservedObject private var workspaceManager = COWorkspaceManager.shared

    @State private var groupingInterval: TimeBasedGroupingInterval = .auto
    @State private var showTimeline = true
    @State private var isRestoring = true

    private let toolID = "TimeBasedGrouping"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "clock.arrow.2.circlepath")
                    .font(.system(size: 14))
                    .foregroundColor(CaptureOneTheme.Colors.activeHighlight)
                Text("Time-Based Grouping")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
            }

            Toggle("Enable Grouping", isOn: $commands.isGroupingEnabled)
                .font(.system(size: 11))

            HStack {
                Text("Interval")
                    .font(.system(size: 11))
                    .foregroundColor(.gray)
                Spacer()
                Picker("", selection: $groupingInterval) {
                    ForEach(TimeBasedGroupingInterval.allCases) { interval in
                        Text(interval.displayName).tag(interval)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 100)
            }

            Toggle("Show Timeline", isOn: $showTimeline)
                .font(.system(size: 11))

            // Placeholder timeline strip
            if showTimeline {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.05))
                    .frame(height: 40)
                    .overlay(
                        Text("Timeline")
                            .font(.system(size: 9))
                            .foregroundColor(.gray)
                    )
            }
        }
        .padding(10)
        .onAppear(perform: restoreState)
        .onChange(of: groupingInterval) { _ in persistState() }
        .onChange(of: showTimeline) { _ in persistState() }
        .onChange(of: commands.timeBasedGroupingInterval) { newValue in
            if groupingInterval != newValue {
                groupingInterval = newValue
            }
        }
    }

    private func restoreState() {
        if let raw = workspaceManager.toolStateValue(toolID: toolID, key: "groupingInterval"),
           let rawValue = Int(raw),
           let interval = TimeBasedGroupingInterval(rawValue: rawValue) {
            groupingInterval = interval
        } else {
            groupingInterval = commands.timeBasedGroupingInterval
        }
        showTimeline = workspaceManager.toolStateValue(toolID: toolID, key: "showTimeline").map { $0 == "true" } ?? true
        commands.timeBasedGroupingInterval = groupingInterval
        isRestoring = false
    }

    private func persistState() {
        guard !isRestoring else { return }
        workspaceManager.setToolStateValue(String(groupingInterval.rawValue), toolID: toolID, key: "groupingInterval")
        commands.timeBasedGroupingInterval = groupingInterval
        workspaceManager.setToolStateValue(String(showTimeline), toolID: toolID, key: "showTimeline")
    }
}
