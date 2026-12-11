import SwiftUI
import AppCoreShared

/// Reconstructed Metadata Inspector Tool.
/// Shows EXIF (Read-only) and IPTC (Editable) metadata.
/// Based on _TtC10CaptureOne21MetadataInspectorTool metadata.
/// Mixed-value display for multi-selection is Main-side UI state (stripped);
/// the session XMP auto-sync policy below is the measured tri-state law.

public struct MetadataInspectorView: View {
    @ObservedObject private var adjustmentController: AdjustmentToolController
    private let fixedVariant: VariantBase?
    @State private var syncPolicy: Int = XMPManager.shared.policyValue

    public init(adjustmentController: AdjustmentToolController) {
        _adjustmentController = ObservedObject(wrappedValue: adjustmentController)
        fixedVariant = nil
    }

    /// Compatibility initializer for callers that already resolved an image.
    public init(image: ImageBase?) {
        _adjustmentController = ObservedObject(wrappedValue: .shared)
        fixedVariant = image?.primaryVariant
    }

    private var variant: VariantBase? { fixedVariant ?? adjustmentController.currentVariant }
    private var image: ImageBase? { variant?.image }

    public var body: some View {
        COToolSection("Metadata", toolID: "Metadata") {
            VStack(alignment: .leading, spacing: 12) {
                // EXIF Section
                VStack(alignment: .leading, spacing: 4) {
                    Text("EXIF").font(.system(size: 9, weight: .bold)).foregroundColor(.gray)
                    
                    if let image = image {
                        let iso = image.exifISO
                        let aperture = image.aperture
                        let focalLength = image.exifFocalLength
                        MetadataRow(label: "ISO", value: iso > 0 ? "\(iso)" : "—")
                        MetadataRow(label: "Aperture", value: aperture > 0 ? "f/\(ExposureMetadata.formatExposure(aperture))" : "—")
                        MetadataRow(label: "Shutter", value: ExposureMetadata.formatShutter(image.shutter))
                        MetadataRow(label: "Focal Length", value: focalLength > 0 ? "\(ExposureMetadata.formatExposure(focalLength)) mm" : "—")
                    } else {
                        Text("No selection").font(.system(size: 11)).foregroundColor(.gray)
                    }
                }
                
                Divider().background(Color.white.opacity(0.1))
                
                VStack(alignment: .leading, spacing: 6) {
                    Text("IPTC - CONTACT").font(.system(size: 9, weight: .bold)).foregroundColor(.gray)

                    if variant != nil {
                        MetadataEditRow(label: "Creator", value: binding(for: .creator))
                        MetadataEditRow(label: "Copyright", value: binding(for: .copyright))
                    } else {
                        Text("No selection").font(.system(size: 11)).foregroundColor(.gray)
                    }
                }

                if variant != nil {
                    Divider().background(Color.white.opacity(0.1))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("IPTC - CONTENT").font(.system(size: 9, weight: .bold)).foregroundColor(.gray)
                        MetadataEditRow(label: "Headline", value: binding(for: .headline))
                        MetadataEditRow(label: "Description", value: binding(for: .description))
                        MetadataEditRow(label: "Title", value: binding(for: .title))
                        MetadataEditRow(label: "Job Identifier", value: binding(for: .jobIdentifier))
                    }

                    Divider().background(Color.white.opacity(0.1))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("IPTC - LOCATION").font(.system(size: 9, weight: .bold)).foregroundColor(.gray)
                        MetadataEditRow(label: "Location", value: binding(for: .location))
                        MetadataEditRow(label: "City", value: binding(for: .city))
                        MetadataEditRow(label: "State / Province", value: binding(for: .state))
                        MetadataEditRow(label: "Country", value: binding(for: .country))
                    }

                    Divider().background(Color.white.opacity(0.1))

                    // The measured session XMP auto-sync policy: one tri-state
                    // integer ("MetadataSyncing" - off / load / load & sync) read
                    // by the original's NSUserDefaults(Image) category and surfaced
                    // through MetadataSynchronizationManager's autoload/autosync
                    // getters, which the ignore window forces off.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("XMP SYNC").font(.system(size: 9, weight: .bold)).foregroundColor(.gray)
                        Picker("", selection: $syncPolicy) {
                            Text("Off").tag(0)
                            Text("Load").tag(1)
                            Text("Load & Sync").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: syncPolicy) { XMPManager.shared.policyValue = $0 }
                        .onReceive(NotificationCenter.default.publisher(for: .COXMPPolicyDidChange)) { _ in
                            syncPolicy = XMPManager.shared.policyValue
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func binding(for field: VariantBase.MetadataField) -> Binding<String> {
        Binding(
            get: { variant?.metadataValue(for: field) ?? "" },
            set: { variant?.setMetadataValue($0, for: field) }
        )
    }
}

enum ExposureMetadata {
    static func formatExposure(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    static func formatShutter(_ value: Double) -> String {
        guard value > 0 else { return "—" }
        if value <= 0.5, let reciprocal = Int(exactly: (1 / value).rounded()) {
            return "1/\(reciprocal) s"
        }
        return "\(formatExposure(value)) s"
    }
}

struct MetadataRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundColor(.gray)
            Spacer()
            Text(value).font(.system(size: 11)).foregroundColor(.white)
        }
    }
}

struct MetadataEditRow: View {
    let label: String
    @Binding var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundColor(.gray)
            TextField("", text: $value)
                .textFieldStyle(PlainTextFieldStyle())
                .font(.system(size: 11))
                .padding(4)
                .background(Color.black.opacity(0.2))
                .cornerRadius(3)
        }
    }
}
