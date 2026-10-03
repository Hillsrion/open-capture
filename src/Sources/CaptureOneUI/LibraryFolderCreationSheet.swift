import AppCoreShared
import SwiftUI

/// Native displayCreateNewFolderDialogWithParentItem: uses a naming sheet, not an
/// immediately created placeholder. Cancel therefore has no filesystem side effects.
struct LibraryFolderCreationSheet: View {
    let parentURL: URL
    let onCreated: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = "untitled folder"
    @State private var errorMessage: String?
    @FocusState private var nameIsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Folder").font(.headline)
            Text(parentURL.path).font(.caption).foregroundColor(.secondary).lineLimit(2)
            HStack {
                Text("Name:")
                TextField("Folder name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameIsFocused)
                    .onSubmit(create)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundColor(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("OK", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            do {
                name = try FolderCreationManager.shared.suggestedName(inside: parentURL)
                nameIsFocused = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func create() {
        do {
            let folder = try AppCommandCenter.shared.createLibraryFolder(inside: parentURL, named: name)
            onCreated(folder)
            dismiss()
        } catch {
            // A manually typed duplicate keeps the naming sheet open, as in C1's
            // isNameTaken:class: + didEndNamingSheet:returnCode:contextInfo: path.
            errorMessage = error.localizedDescription
        }
    }
}
