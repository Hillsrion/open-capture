import AppCoreShared
import SwiftUI

/// The two Histogram indicators share the Viewer's exposure warning command.
/// Shadows have an additional opt-in in the exposure preferences.
struct ExposureWarningControls: View {
    @ObservedObject private var commands = AppCommandCenter.shared
    @ObservedObject private var preferences = COPreferenceManager.shared

    var body: some View {
        let settings = preferences.exposureSettings
        let shadows = commands.showExposureWarning && settings.showShadowWarning
        HStack {
            Button {
                preferences.exposureSettings.showShadowWarning = !shadows
                if !shadows { commands.showExposureWarning = true }
            } label: {
                Image(systemName: "triangle.fill")
                    .rotationEffect(.degrees(180))
                    .foregroundColor(shadows ? settings.shadowColor : .gray)
            }
            .help("Shadow Warning")
            .accessibilityLabel("Shadow Warning")
            Spacer()
            Button {
                commands.showExposureWarning.toggle()
            } label: {
                Image(systemName: "triangle.fill")
                    .foregroundColor(commands.showExposureWarning ? settings.highlightColor : .gray)
            }
            .help("Exposure Warning (⌘E)")
            .accessibilityLabel("Exposure Warning")
        }
        .buttonStyle(.plain)
        .font(.system(size: 8))
        .padding(.horizontal, 4)
    }
}
