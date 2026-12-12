import Cocoa
import SwiftUI
import AppCoreShared
import DataCore
import ImageCore
import CaptureOneUI

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var window: NSWindow!
    private var recipeLibraryURL: URL?

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        print("[System] App launched. Initializing...")
        
        // Register defaults
        UserDefaults.standard.register(defaults: [
            "COOpenMostRecentAtStartup": true
        ])
        
        // 1. Initialize Reconstructed Core (with safety)
        let _ = B2CIdentityManager.shared
        let _ = LicenseInfo()
        
        // 1.5 Setup Plugins (INT-003)
        COPluginManager.shared.discoverPlugins()
        
        // 1.5.5 Preheat AI Models (AI-OPT)
        AIPreheatManager.shared.preheatAllModels()
        
        // 1.5.6 Start Input Monitoring (INT-002)
        ShortcutInputHandler.shared.startMonitoring()
        
        // 1.6 Setup Hardware Controllers (INT-005)
        HardwareControllerManager.shared.actionDelegate = AdjustmentToolController.shared
        
        // 2. Setup Context — context is now created per-document in newCatalog/newSession
        
        restoreRecipeLibrary()
        NSApp.mainMenu = buildMainMenu()

        // 3. Document Lifecycle parity (UI-211)
        let openMostRecent = UserDefaults.standard.bool(forKey: "COOpenMostRecentAtStartup")
        let recentPaths = CORecentDocumentManager.shared.openDocumentPaths

        if ProcessInfo.processInfo.environment["CAPTUREONE_BYPASS_START"] == "1" {
            print("[System] Bypassing Start Window, creating New Catalog...")
            Task { @MainActor in
                AppCommandCenter.shared.newCatalog()
            }
        } else if openMostRecent && !recentPaths.isEmpty {
            print("[System] Reopening \(recentPaths.count) documents...")
            for path in recentPaths {
                let url = URL(fileURLWithPath: path)
                AppCommandCenter.shared.openDocument(at: url)
            }
        } else {
            print("[System] Showing Start Window...")
            COWindowManager.shared.showStartWindow()
        }
        
        // Ensure app comes to front
        NSApp.activate(ignoringOtherApps: true)
        
        print("[System] Initialization complete. Window should be visible.")
    }

    func applicationWillTerminate(_ notification: Notification) {
        print("[System] App will terminate. Saving state...")
        if let recipeLibraryURL {
            do {
                try FileManager.default.createDirectory(
                    at: recipeLibraryURL.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try OutputRecipeManager.shared.saveRecipes(to: recipeLibraryURL)
            } catch {
                print("[System] Could not save export recipes: \(error.localizedDescription)")
            }
        }
        COWindowManager.shared.isQuitting = true
    }

    private func restoreRecipeLibrary() {
        guard let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return }
        let url = directory.appendingPathComponent("OpenC1", isDirectory: true)
            .appendingPathComponent("ExportRecipes.plist")
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try OutputRecipeManager.shared.loadRecipes(from: url)
            }
            recipeLibraryURL = url
        } catch {
            print("[System] Could not reopen export recipes: \(error.localizedDescription)")
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false // Return to start window on last document close
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        print("[System] Received request to open file: \(filename)")
        let url = URL(fileURLWithPath: filename)
        
        // Add to recent documents
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        
        let ext = url.pathExtension.lowercased()
        if ext == "cosessiondb" || ext == "cocatalogdb" {
            Task { @MainActor in
                print("[System] Loading database at: \(url.path)")
                // Load the session/catalog into the shared AppCommandCenter
                AppCommandCenter.shared.openDocument(at: url)
                
                // Ensure the main window is visible
                if let window = NSApp.mainWindow {
                    window.makeKeyAndOrderFront(nil)
                }
            }
            return true
        }
        
        return false
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleFocusMask(_:)) {
            menuItem.state = AppCommandCenter.shared.showFocusMask ? .on : .off
        }
        if menuItem.action == #selector(zoomViewer(_:)) || menuItem.action == #selector(toggleBeforeAfter(_:))
            || menuItem.action == #selector(switchBeforeAfterMode(_:)) {
            return !(NSApp.keyWindow?.firstResponder is NSText)
        }
        return true
    }

    // MARK: - Menu Actions

    @MainActor
    @objc func importImages(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.presentImport() }
    }

    @MainActor
    @objc func exportImages(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.presentExport() }
    }

    @MainActor
    @objc func newCatalog(_ sender: Any?) {
        print("[Menu] New Catalog clicked")
        Task { @MainActor in 
            print("[Menu] Task: newCatalog")
            AppCommandCenter.shared.newCatalog() 
        }
    }

    @MainActor
    @objc func newSession(_ sender: Any?) {
        print("[Menu] New Session clicked")
        Task { @MainActor in 
            print("[Menu] Task: newSession")
            AppCommandCenter.shared.newSession() 
        }
    }

    @MainActor
    @objc func openDocument(_ sender: Any?) {
        print("[Menu] Open Document clicked")
        Task { @MainActor in AppCommandCenter.shared.openDocument() }
    }

    @MainActor
    @objc func printImages(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.presentPrint() }
    }

    @MainActor
    @objc func openLivePreview(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.openLivePreview() }
    }

    @MainActor
    @objc func openViewerWindow(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.openViewerWindow() }
    }

    @MainActor
    @objc func openCullingWindow(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.openCullingWindow() }
    }

    @MainActor
    @objc func showPreferences(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.presentPreferences() }
    }

    @MainActor
    @objc func showKeyboardShortcuts(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.presentKeyboardShortcuts() }
    }

    @MainActor
    @objc func zoomViewer(_ item: NSMenuItem) {
        ViewerZoomCommand(rawValue: item.tag)?.sendToKeyWindow()
    }

    @MainActor
    @objc func toggleBeforeAfter(_ sender: Any?) {
        Task { @MainActor in COBeforeAfterToolController.shared.toggle() }
    }

    @MainActor
    @objc func switchBeforeAfterMode(_ sender: Any?) {
        Task { @MainActor in COBeforeAfterToolController.shared.switchMode() }
    }

    @MainActor
    @objc func toggleExposureWarning(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.showExposureWarning.toggle() }
    }

    @MainActor
    @objc func toggleFocusMask(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.showFocusMask.toggle() }
    }

    @MainActor
    @objc func toggleProofing(_ sender: Any?) {
        Task { @MainActor in AdjustmentToolController.shared.isSoftProofingEnabled.toggle() }
    }

    @MainActor
    @objc func toggleGrid(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.showGridOverlay.toggle() }
    }

    @MainActor
    @objc func showTips(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.showTips() }
    }

    @MainActor
    @objc func undo(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.undo() }
    }

    @MainActor
    @objc func redo(_ sender: Any?) {
        Task { @MainActor in AppCommandCenter.shared.redo() }
    }

    @MainActor
    @objc func selectWorkspace(_ sender: NSMenuItem) {
        let name = sender.title
        Task { @MainActor in
            COWorkspaceManager.shared.loadWorkspace(named: name)
        }
    }

    @MainActor
    @objc func saveWorkspace(_ sender: Any?) {
        let panel = NSSavePanel()
        panel.title = "Save Workspace"
        panel.nameFieldStringValue = COWorkspaceManager.shared.activeWorkspace.name
        if panel.runModal() == .OK, let name = panel.url?.lastPathComponent.replacingOccurrences(of: ".coworkspace", with: "") {
            Task { @MainActor in
                COWorkspaceManager.shared.activeWorkspace.name = name
                COWorkspaceManager.shared.saveWorkspace()
            }
        }
    }

    // MARK: - Menu Builder

    @MainActor
    private func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "Preferences...", action: #selector(showPreferences(_:)), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Capture One", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu
        
        fileMenu.addItem(withTitle: "New Catalog...", action: #selector(newCatalog(_:)), keyEquivalent: "n").target = self
        fileMenu.addItem(withTitle: "New Session...", action: #selector(newSession(_:)), keyEquivalent: "N").target = self
        fileMenu.addItem(withTitle: "Open...", action: #selector(openDocument(_:)), keyEquivalent: "o").target = self
        
        let openRecentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let openRecentMenu = NSMenu(title: "Open Recent")
        openRecentMenu.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
        openRecentItem.submenu = openRecentMenu
        fileMenu.addItem(openRecentItem)
        
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Import Images...", action: #selector(importImages(_:)), keyEquivalent: "i").target = self
        let exportImagesItem = fileMenu.addItem(withTitle: "Export Images...", action: #selector(exportImages(_:)), keyEquivalent: "d")
        exportImagesItem.target = self
        exportImagesItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: "Print...", action: #selector(printImages(_:)), keyEquivalent: "p").target = self
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: #selector(undo(_:)), keyEquivalent: "z").target = self
        editMenu.addItem(withTitle: "Redo", action: #selector(redo(_:)), keyEquivalent: "Z").target = self
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Keyboard Shortcuts...", action: #selector(showKeyboardShortcuts(_:)), keyEquivalent: "k").target = self

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu
        let zoomMenu = NSMenu(title: "Customize Viewer")
        viewMenu.addItem(withTitle: zoomMenu.title, action: nil, keyEquivalent: "").submenu = zoomMenu
        let zoomCommands: [(String, String, ViewerZoomCommand)] = [
            ("To Fit", ",", .fit), ("100%", ".", .actual), ("200%", "", .twice), ("400%", "", .fourTimes),
            ("Zoom In", "+", .increase), ("Zoom Out", "-", .decrease)
        ]
        for (title, key, command) in zoomCommands {
            let item = zoomMenu.addItem(withTitle: title, action: #selector(zoomViewer(_:)), keyEquivalent: key)
            item.target = self
            item.tag = command.rawValue
            item.keyEquivalentModifierMask = command == .increase || command == .decrease ? .command : []
        }
        let comparison = viewMenu.addItem(withTitle: "Before/After", action: #selector(toggleBeforeAfter(_:)), keyEquivalent: "y")
        comparison.target = self
        comparison.keyEquivalentModifierMask = []
        let comparisonMode = viewMenu.addItem(withTitle: "Switch Before/After Mode", action: #selector(switchBeforeAfterMode(_:)), keyEquivalent: "y")
        comparisonMode.target = self
        comparisonMode.keyEquivalentModifierMask = .shift
        viewMenu.addItem(withTitle: "Exposure Warning", action: #selector(toggleExposureWarning(_:)), keyEquivalent: "e").target = self
        viewMenu.addItem(withTitle: "Focus Mask", action: #selector(toggleFocusMask(_:)), keyEquivalent: "").target = self
        viewMenu.addItem(withTitle: "Recipe Proofing", action: #selector(toggleProofing(_:)), keyEquivalent: "r").target = self
        viewMenu.addItem(withTitle: "Grid Overlay", action: #selector(toggleGrid(_:)), keyEquivalent: "g").target = self

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        
        let workspaceItem = NSMenuItem(title: "Workspace", action: nil, keyEquivalent: "")
        let workspaceMenu = NSMenu(title: "Workspace")
        workspaceItem.submenu = workspaceMenu
        
        // Populate with available workspaces (Mocked for now, in real app would list files in Application Support)
        let defaultWS = ["Default", "Simplified", "Wedding", "Dual Monitor"]
        for ws in defaultWS {
            let item = workspaceMenu.addItem(withTitle: ws, action: #selector(selectWorkspace(_:)), keyEquivalent: "")
            item.target = self
            if COWorkspaceManager.shared.activeWorkspace.name == ws {
                item.state = .on
            }
        }
        
        workspaceMenu.addItem(.separator())
        workspaceMenu.addItem(withTitle: "Save Workspace...", action: #selector(saveWorkspace(_:)), keyEquivalent: "").target = self
        
        windowMenu.addItem(workspaceItem)
        windowMenu.addItem(.separator())
        
        windowMenu.addItem(withTitle: "Live View", action: #selector(openLivePreview(_:)), keyEquivalent: "l").target = self
        windowMenu.addItem(withTitle: "New Viewer", action: #selector(openViewerWindow(_:)), keyEquivalent: "V").target = self
        windowMenu.addItem(withTitle: "Culling", action: #selector(openCullingWindow(_:)), keyEquivalent: "").target = self
        NSApp.windowsMenu = windowMenu

        let helpMenuItem = NSMenuItem()
        mainMenu.addItem(helpMenuItem)
        let helpMenu = NSMenu(title: "Help")
        helpMenuItem.submenu = helpMenu
        helpMenu.addItem(withTitle: "Capture One Tips", action: #selector(showTips(_:)), keyEquivalent: "?").target = self

        return mainMenu
    }
}

autoreleasepool {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
