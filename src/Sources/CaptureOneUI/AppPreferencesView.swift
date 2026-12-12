import SwiftUI
import AppCoreShared

public struct AppPreferencesView: View {
    @State private var selection: PreferencesSection = .general
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Preferences", selection: $selection) {
                ForEach(PreferencesSection.allCases, id: \.self) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .padding(16)

            Divider()

            Group {
                switch selection {
                case .general:
                    GeneralPreferencesPane()
                case .exposure:
                    ExposurePreferencesPane()
                        .padding(16)
                case .focus:
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Focus Mask").font(.title3.weight(.semibold))
                        FocusMaskControls()
                        Spacer()
                        Button("Defaults") { COFocusMaskSettings.shared.reset() }
                    }
                    .frame(maxWidth: 420)
                    .padding(20)
                case .shortcuts:
                    ShortcutEditorView()
                        .padding(16)
                case .catalogAndSession:
                    CatalogAndSessionPreferencesView()
                        .padding(16)
                case .plugins:
                    PluginsPreferencesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(CaptureOneTheme.Colors.activeHighlight)
                .padding(16)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(CaptureOneTheme.Colors.panelBackground)
        .foregroundColor(.white)
    }
}

private enum PreferencesSection: CaseIterable {
    case general
    case exposure
    case focus
    case shortcuts
    case catalogAndSession
    case plugins

    var title: String {
        switch self {
        case .general:
            return "General"
        case .exposure:
            return "Exposure"
        case .focus:
            return "Focus"
        case .shortcuts:
            return "Shortcuts"
        case .catalogAndSession:
            return "Catalog / Session"
        case .plugins:
            return "Plugins"
        }
    }
}

private struct GeneralPreferencesPane: View {
    @ObservedObject private var commands = AppCommandCenter.shared
    @ObservedObject private var beforeAfterController = COBeforeAfterToolController.shared
    @AppStorage("COOpenMostRecentAtStartup") private var openMostRecent: Bool = true
    @AppStorage(XMPManager.preferSidecarDefaultsKey) private var preferSidecarMetadata = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("General")
                .font(.title3.weight(.semibold))

            Toggle("Open most recent session/catalog at startup", isOn: $openMostRecent)
            Toggle("Enable Before/After in Viewer", isOn: $beforeAfterController.isEnabled)
            Toggle("Show Grid Overlay", isOn: $commands.showGridOverlay)
            Toggle("Show Exposure Warning", isOn: $commands.showExposureWarning)
            Toggle("Show Focus Mask", isOn: $commands.showFocusMask)
            Toggle("Edit Selected Only", isOn: $commands.editSelectedOnly)
            Toggle("Prefer XMP sidecar metadata", isOn: $preferSidecarMetadata)

            Spacer()
        }
        .padding(20)
    }
}

private struct ExposurePreferencesPane: View {
    @ObservedObject private var preferences = COPreferenceManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Exposure Warning").fontWeight(.semibold)
                Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: 1)
            }
            warningRow("Highlight", color: $preferences.exposureSettings.highlightColor,
                       level: $preferences.exposureSettings.highlightThreshold, range: 155...255)
            Toggle("Enable Shadow Warning", isOn: $preferences.exposureSettings.showShadowWarning)
            warningRow("Shadow", color: $preferences.exposureSettings.shadowColor,
                       level: $preferences.exposureSettings.shadowThreshold, range: 0...100)
                .disabled(!preferences.exposureSettings.showShadowWarning)
            Spacer()
            HStack {
                Spacer()
                Button("Defaults") { preferences.exposureSettings = .init() }
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .padding(20)
    }

    private func warningRow(_ label: String, color: Binding<Color>, level: Binding<Double>,
                            range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            ColorPicker("\(label) Color", selection: color, supportsOpacity: false)
                .labelsHidden()
                .accessibilityLabel("\(label) Color")
            Slider(value: level, in: range, step: 1)
                .accessibilityLabel("\(label) Threshold")
            TextField("\(label) Threshold", value: Binding(
                get: { level.wrappedValue },
                set: { level.wrappedValue = min(range.upperBound, max(range.lowerBound, $0.rounded())) }
            ), format: .number.precision(.fractionLength(0)))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 42)
        }
    }
}

private struct CatalogAndSessionPreferencesView: View {
    @AppStorage("COOpenInNewWindow") private var openInNewWindow: Bool = true
    @AppStorage("COEnableSessionFolders") private var enableSessionFolders: Bool = true
    @AppStorage("COIncludeOutputFolder") private var includeOutputFolder: Bool = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Catalog and Session")
                .font(.title3.weight(.semibold))
                
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Open in new window", isOn: $openInNewWindow)
                Text("Changes to window behavior will take effect next time you open a document.")
                    .font(.caption)
                    .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                    .padding(.leading, 24)
            }
            
            VStack(alignment: .leading, spacing: 12) {
                Text("Session Defaults").font(.headline)
                Toggle("Enable Session Folders", isOn: $enableSessionFolders)
                Toggle("Include Output Folder", isOn: $includeOutputFolder)
            }
            
            Spacer()
        }
        .padding(20)
    }
}
