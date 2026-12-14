import AppKit
import AppCoreShared

/// The Window menu owns this controller for the lifetime of the application.
/// Menu item titles are display names. An older user file can share a title
/// with a bundled preset, so actions carry the full reference.
@MainActor
public final class WorkspaceMenuController: NSObject, NSMenuDelegate {
    public let menu = NSMenu(title: "Workspace")
    private let manager: COWorkspaceManager
    private var entries: [WorkspaceReference] = []

    public init(manager: COWorkspaceManager = .shared) {
        self.manager = manager
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        menuNeedsUpdate(menu)
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        let references = manager.workspaceReferences
        if entries != references {
            menu.removeAllItems()
            entries = references
            let firstUser = entries.first { !$0.isPreset }
            for reference in entries {
                if reference == firstUser {
                    menu.addItem(.separator())
                }
                let item = menu.addItem(withTitle: reference.name, action: #selector(select(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = reference
                if case .file(let url) = reference { item.toolTip = url.path }
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Save Workspace…", action: #selector(save(_:)), keyEquivalent: "").target = self
        }
        updateCheckmarks()
    }

    private func updateCheckmarks() {
        let selected = manager.selection ?? .preset("Default")
        for item in menu.items {
            guard let reference = item.representedObject as? WorkspaceReference else { continue }
            item.state = reference == selected ? .on : .off
        }
    }

    @objc private func select(_ sender: NSMenuItem) {
        guard let reference = sender.representedObject as? WorkspaceReference else { return }
        do {
            try manager.selectWorkspace(reference)
            updateCheckmarks()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func save(_ sender: NSMenuItem) {
        let alert = NSAlert()
        alert.messageText = "Save Workspace"
        alert.informativeText = "Enter a name for the current workspace."
        let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 301, height: 26))
        field.addItems(withObjectValues: entries.filter { !$0.isPreset }.map(\.name))
        field.placeholderString = "Workspace name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        while alert.runModal() == .alertFirstButtonReturn {
            do {
                try manager.saveWorkspaceCopy(named: field.stringValue)
                menuNeedsUpdate(menu)
                return
            } catch {
                alert.informativeText = error.localizedDescription
                field.selectText(nil)
            }
        }
    }
}
