import SwiftUI
import AppCoreShared

public struct NewSessionWindowView: View {
    @StateObject private var controller: COSessionBuilderController
    @ObservedObject private var commands = AppCommandCenter.shared
    @State private var creationError: AppNotice?

    public init(location: URL? = nil) {
        _controller = StateObject(wrappedValue: COSessionBuilderController(location: location))
    }

    public var body: some View {
        VStack(spacing: 0) {
            Text("New Session")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(CaptureOneTheme.Colors.panelBackground)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leading, verticalSpacing: 6) {
                        row("Name") { TextField("", text: $controller.sessionName).accessibilityLabel("Name") }
                        row("Location") {
                            HStack {
                                Text(controller.location.path).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("…", action: selectLocation).accessibilityLabel("Choose location")
                            }
                        }
                    }
                    DisclosureGroup("Subfolders settings") {
                        Grid(alignment: .leading, verticalSpacing: 6) {
                            row("Capture Folder") { TextField("", text: $controller.captureFolder) }
                            row("Selects Folder") { TextField("", text: $controller.selectsFolder) }
                            row("Output Folder") { TextField("", text: $controller.outputFolder) }
                            row("Trash Folder") { TextField("", text: $controller.trashFolder) }
                        }
                        .padding(.top, 6)
                    }
                    Toggle("Add capture folders", isOn: $controller.addCaptureFolders)
                    if controller.addCaptureFolders { captureFolders }
                }
                .padding(20)
            }
            HStack(spacing: 14) {
                Spacer()
                Button("Cancel") { commands.presentedSheet = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Done") {
                    perform { try commands.createSession(using: controller) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CaptureOneTheme.Colors.activeHighlight)
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 550, height: controller.addCaptureFolders ? 486 : 328)
        .controlSize(.small)
        .background(CaptureOneTheme.Colors.applicationBackground)
        .preferredColorScheme(.dark)
        .alert(item: $creationError) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message))
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label + ":").frame(width: 108, alignment: .trailing)
            content()
        }
    }

    private var captureFolders: some View {
        Grid(alignment: .leading, verticalSpacing: 8) {
            row("Method") {
                Picker("Method", selection: Binding(get: { controller.mode }, set: { method in
                    perform { try controller.selectMethod(method) }
                })) {
                    Text("Manual").tag(COSessionBuilderController.CreationMode.manual)
                    Text("Automated").tag(COSessionBuilderController.CreationMode.automated)
                }.labelsHidden().frame(width: 136)
            }
            if controller.mode == .manual {
                row("Folder names") {
                    TextEditor(text: $controller.folderList)
                        .frame(height: 130)
                        .accessibilityLabel("Folder names")
                }
                row("") { Text("Use “/” to create subfolders (e.g. Parent/Child)").foregroundColor(.secondary) }
                row("Delimiter") {
                    Picker("Delimiter", selection: $controller.delimiter) {
                        ForEach(COFolderTemplateService.Delimiter.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }.labelsHidden().frame(width: 136)
                }
            } else {
                series("Folder name", $controller.folders)
                if controller.addSubfolders { series("Subfolders", $controller.subfolders) }
                row("") {
                    Button(controller.addSubfolders ? "Remove subfolders" : "Add subfolders") {
                        controller.addSubfolders.toggle()
                    }
                }
                row("Sample") {
                    Text((try? controller.capturePaths().first) ?? "Check folder names and counts")
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }

    @ViewBuilder
    private func series(_ label: String, _ value: Binding<COFolderTemplateService.Series>) -> some View {
        row(label) {
            HStack {
                TextField("", text: value.format).accessibilityLabel(label)
                Menu("…") {
                    Button("Session Name") { value.wrappedValue.format += "[Session Name]" }
                    ForEach(1...6, id: \.self) { digits in
                        Button("\(digits) Digit Counter") { value.wrappedValue.format += "[\(digits) Digit Counter]" }
                    }
                }.frame(width: 46).accessibilityLabel("Insert token")
            }
        }
        row("Folder count") {
            HStack {
                TextField("", value: value.count, format: .number.grouping(.never))
                    .accessibilityLabel(label + " count").frame(width: 56)
                Text("Counter starts at:")
                TextField("", value: value.start, format: .number.grouping(.never))
                    .accessibilityLabel(label + " counter start").frame(width: 56)
            }
        }
    }

    private func selectLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = controller.location
        if panel.runModal() == .OK, let url = panel.url { controller.location = url }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch { creationError = AppNotice(title: "Creation Error", message: error.localizedDescription) }
    }
}
