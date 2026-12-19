import AppKit
import MetalKit
import CoreImage
import SwiftUI
import DataCore
@testable import AppCoreShared
@testable import CaptureOneUI

@MainActor private final class LocalDocuments: NSDocumentController {
    override func noteNewRecentDocumentURL(_ url: URL) {}
}

@main @MainActor struct SessionWorkflow {
    struct Failure: Error {
        let detail: String
        init(_ text: String) { detail = text }
    }

    static func main() {
        setbuf(stdout, nil)
        do {
            try run()
        } catch {
            print("FAIL", error)
            exit(1)
        }
    }

    static func tick(_ seconds: TimeInterval = 0.1) {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            while let event = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while Date() < deadline
    }

    static func capture(_ window: NSWindow, _ name: String) throws {
        guard let output = ProcessInfo.processInfo.environment["SESSION_PROOFS"],
              let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure("view") }
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: output).appendingPathComponent(name + ".png")
        try rep.representation(using: .png, properties: [:])?.write(to: url, options: .withoutOverwriting)
    }

    static func click(_ window: NSWindow, _ x: CGFloat, _ y: CGFloat) {
        let point = NSPoint(x: x, y: y)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        window.sendEvent(event(.leftMouseDown))
        tick()
        window.sendEvent(event(.leftMouseUp))
        tick(0.45)
    }

    // Route taps to the actual SwiftUI scroll document in this non-activating process.
    static func tapRow(_ document: NSWindow, _ x: CGFloat, _ y: CGFloat) throws {
        document.makeKey()
        let p = NSPoint(x: x, y: y)
        guard let view = document.contentView?.hitTest(p) else { throw Failure("row hit test") }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: document.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        tick(0.5)
    }

    /// AppKit cacheDisplay omits CAMetalLayer contents. Acquire the actual
    /// drawable, let the production delegate submit it and wait on its queue.
    static func readViewerSurface(in window: NSWindow, name: String, renderer: CIContext) throws -> [UInt8] {
        func surface(_ view: NSView) -> MTKView? {
            if let metal = view as? MTKView, metal.delegate is COMTRView.Coordinator { return metal }
            for child in view.subviews {
                if let metal = surface(child) { return metal }
            }
            return nil
        }

        tick(0.7)
        guard let content = window.contentView, let view = surface(content),
              let coordinator = view.delegate as? COMTRView.Coordinator, coordinator.image != nil,
              let queue = coordinator.commandQueue, let target = view.currentDrawable else {
            throw Failure("Metal Viewer unavailable")
        }
        let texture = target.texture
        coordinator.draw(in: view)
        guard let fence = queue.makeCommandBuffer() else { throw Failure("Metal queue") }
        fence.commit()
        fence.waitUntilCompleted()
        guard fence.status == .completed,
              let probe = CIImage(mtlTexture: texture, options: [.colorSpace: CGColorSpaceCreateDeviceRGB()]) else {
            throw Failure("Metal texture readback")
        }

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var rgba = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        renderer.render(probe, toBitmap: &rgba, rowBytes: texture.width * 4,
                        bounds: probe.extent, format: .RGBA8, colorSpace: space)
        let levels = Set(stride(from: 0, to: rgba.count, by: 4).map { rgba[$0] }).count
        print("CHECK Metal", name, texture.width, texture.height, "red levels", levels)
        guard levels > 1 else { throw Failure("empty Metal surface") }
        if let directory = ProcessInfo.processInfo.environment["SESSION_PROOFS"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
            guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure("existing proof") }
            try renderer.writePNGRepresentation(of: probe.oriented(.downMirrored), to: url,
                                                format: .RGBA8, colorSpace: space)
        }
        return rgba
    }

    static func run() throws {
        let documents = LocalDocuments()
        NSApplication.shared.setActivationPolicy(.prohibited)
        guard NSDocumentController.shared === documents else { throw Failure("recent document isolation") }
        let fm = FileManager.default
        let test = fm.temporaryDirectory.appendingPathComponent("OpenC1-Session-" + UUID().uuidString)
        let source = test.appendingPathComponent("Copies")
        let workspace = test.appendingPathComponent("Workspace")
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: test) }
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        for i in 1...2 {
            try fm.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[i]),
                            to: source.appendingPathComponent("Photo\(i).CR3"))
        }
        COWorkspaceManager.persistenceDirectoryOverride = workspace
        COWorkspaceManager.shared.activeWorkspace = try DefaultWorkspacePresetLoader()
            .makeWorkspace(windowKind: .session, name: "Session Check")
        let commands = AppCommandCenter.shared
        let controls = AdjustmentToolController.shared
        let db = DataCoreManager.shared
        defer { db.closeDatabase() }
        let history = CORecentDocumentManager.shared
        guard history.recentDocuments.isEmpty else { throw Failure("unexpected user defaults") }
        let windows = COWindowManager.shared
        windows.showStartWindow(defaultSessionLocation: test)
        tick(0.4)
        guard let start = NSApp.windows.first(where: { $0.identifier?.rawValue == "StartWindow" }) else {
            throw Failure("start window")
        }
        try capture(start, "start")
        click(start, 185, 29)
        guard let sheet = start.attachedSheet, commands.presentedSheet == .newSession else {
            throw Failure("New Session")
        }
        let name = "Test Prises 01"
        guard let field = sheet.firstResponder as? NSTextView else { throw Failure("name field") }
        field.selectAll(nil)
        field.insertText(name, replacementRange: field.selectedRange())
        tick()
        try capture(sheet, "form")
        let begin = Date()
        click(sheet, 512, 24)
        tick(0.35)
        let root = test.appendingPathComponent(name)
        let wrapper = root.appendingPathComponent(name + ".cosession")
        let database = root.appendingPathComponent(name + ".cosessiondb")
        let destination = root.appendingPathComponent("Capture")
        guard commands.presentedSheet == nil, !start.isVisible,
              let session = commands.session, session.name == name,
              let document = NSApp.windows.first(where: { $0.title == name && $0.isVisible }),
              db.documentURL?.standardizedFileURL == database.standardizedFileURL,
              try db.importDestinationURL().standardizedFileURL.path == destination.standardizedFileURL.path,
              history.recentDocuments.map(\.path) == [wrapper.path] else {
            print("CHECK created", commands.session?.name as Any, db.documentURL as Any,
                  history.recentDocuments.map(\.path), NSApp.windows.map { ($0.title, $0.isVisible) })
            throw Failure("Done")
        }
        let bytes = try Data(contentsOf: database).count
        print("CHECK created", bytes, "bytes", Date().timeIntervalSince(begin), "seconds with UI waits")
        try capture(document, "created")
        let importer = try commands.configureImportLaunch(sourceURL: source)
        let deadline = Date().addingTimeInterval(30)
        while importer.discoveredURLs.count != 2, Date() < deadline { tick() }
        guard importer.discoveredURLs.count == 2 else { throw Failure("scan") }
        importer.pickedState.selectAll(importer.discoveredURLs)
        let importStart = Date()
        importer.startImport()
        while Date() < deadline {
            if case .completed = importer.status { break }
            if case .failed(let error) = importer.status { throw error }
            tick()
        }
        tick(0.4)
        print("CHECK import", importer.status, commands.browser.items.count, Date().timeIntervalSince(importStart))
        guard case .completed(2) = importer.status, commands.browser.items.count == 2 else {
            throw Failure("import and display")
        }
        let variants = commands.browser.items.map(\.variant)
        controls.currentVariant = variants[0]
        commands.setRating(5)
        commands.setColorTag(.red)
        controls.currentVariant = variants[1]
        commands.setRating(2)
        commands.setColorTag(.green)
        func checkMetadata(_ rating: Int, _ tag: VariantBase.ColorTag) throws {
            let item = variants[1]
            let row = try db.reader().fetchVariantMetadata(uuid: item.variantUUID)
            guard item.rating == rating, item.colorTag == tag,
                  row["ZBASIC_RATING"] as? Int == rating, row["ZCOLOR_TAG_INDEX"] as? Int == tag.rawValue,
                  variants[0].rating == 5, variants[0].colorTag == .red else {
                print("CHECK metadata", item.rating, item.colorTag, row["ZBASIC_RATING"] as Any,
                      row["ZCOLOR_TAG_INDEX"] as Any, commands.notice?.message as Any)
                throw Failure("undo or redo")
            }
        }
        try checkMetadata(2, .green)
        commands.undo()
        try checkMetadata(2, .none)
        commands.undo()
        try checkMetadata(0, .none)
        commands.redo()
        try checkMetadata(2, .none)
        commands.redo()
        try checkMetadata(2, .green)
        print("CHECK undo redo rating and color, SQLite and sibling values")
        tick()
        let expected = Dictionary(uniqueKeysWithValues: zip(variants.map(\.variantUUID), [5, 2]))
        func checkBrowser() throws {
            let view = COImageBrowserView(browser: commands.browser, predicate: .constant(controls.activePredicate),
                                          selectedVariant: .constant(controls.currentVariant))
            let actual = commands.browser.items.map(\.variant)
            guard actual.count == 2, actual.allSatisfy({ expected[$0.variantUUID] == $0.rating }),
                  Set(actual.map(\.variantUUID)) == Set(expected.keys),
                  actual.allSatisfy({ $0.colorTag == ($0.rating == 5 ? .red : .green) }),
                  view.filteredItems.count == 1, view.filteredItems.first?.id == variants[0].variantUUID else {
                print("CHECK ratings", actual.map(\.rating), "filtered", view.filteredItems.count)
                throw Failure("rating or filter")
            }
            print("CHECK ratings 5 2, visible", view.filteredItems.count)
        }
        try capture(document, "rated")
        try tapRow(document, 55, 432)
        guard controls.activePredicate.minRating == 5, controls.activePredicate.maxRating == 5 else {
            print("CHECK predicate", controls.activePredicate, document.contentView!.bounds, document.contentLayoutRect, document.isKeyWindow)
            try capture(document, "miss")
            throw Failure("Filters tool")
        }
        tick(0.6)
        try checkBrowser()
        guard controls.currentVariant?.variantUUID == variants[0].variantUUID,
              commands.browser.navigationItems.map(\.id) == [variants[0].variantUUID] else {
            throw Failure("hidden selection")
        }
        let renderer = CIContext(options: [.cacheIntermediates: false])
        func viewerSample() throws -> [UInt8] {
            let deadline = Date().addingTimeInterval(30)
            let path = variants[0].image?.path
            while controls.viewerInspection.frame?.path != path, Date() < deadline { tick() }
            guard let frame = controls.viewerInspection.frame, frame.path == path,
                  let preview = frame.preview(), !preview.extent.isEmpty else { throw Failure("viewer frame") }
            let extent = preview.extent
            let sample = preview.transformed(by: .init(translationX: -extent.minX, y: -extent.minY))
                .transformed(by: .init(scaleX: 64 / extent.width, y: 64 / extent.height))
            var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
            renderer.render(sample, toBitmap: &pixels, rowBytes: 64 * 4,
                            bounds: CGRect(x: 0, y: 0, width: 64, height: 64), format: .RGBA8,
                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            guard Set(stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }).count > 1 else {
                throw Failure("empty Viewer")
            }
            print("CHECK viewer frame", extent, pixels.count)
            return pixels
        }
        let beforeClose = try viewerSample()
        let gpu = try readViewerSurface(in: document, name: "gpu-before", renderer: renderer)
        try capture(document, "filtered")
        controls.activePredicate = COFilterPredicate()
        document.close()
        tick(0.4)
        print("CHECK closed", history.openDocumentPaths.count, "db", db.db != nil, "session", commands.session != nil)
        guard !document.isVisible, history.openDocumentPaths.isEmpty, db.db == nil, commands.session == nil,
              controls.currentVariant == nil, commands.browser.items.isEmpty else { throw Failure("close") }
        let generation = db.databaseGeneration
        guard let recent = NSApp.windows.first(where: { $0.identifier?.rawValue == "StartWindow" && $0.isVisible })
        else { throw Failure("recent window") }
        try capture(recent, "recent")
        try tapRow(recent, 130, 350)
        try capture(recent, "selected")
        click(recent, 632, 30)
        tick(1.0)
        guard let reopened = NSApp.windows.first(where: { $0.title == name && $0.isVisible }),
              reopened !== document, commands.session !== session, commands.session?.documentUUID == session.documentUUID,
              db.databaseGeneration != generation, commands.browser.dataSource.count == 2 else {
            print("CHECK reopen", commands.notice?.message as Any, commands.browser.dataSource.count)
            throw Failure("reopen")
        }
        try capture(reopened, "reopened")
        controls.activePredicate.minRating = 5
        controls.activePredicate.maxRating = 5
        controls.activePredicate.colorTags = [VariantBase.ColorTag.red.rawValue]
        tick()
        try checkBrowser()
        guard try viewerSample() == beforeClose else { throw Failure("viewer changed after reopen") }
        print("CHECK viewer sample unchanged after reopen")
        let reopenedGPU = try readViewerSurface(in: reopened, name: "gpu-after", renderer: renderer)
        guard gpu == reopenedGPU else { throw Failure("Metal surface changed after reopen") }
        print("CHECK Metal bytes unchanged", gpu.count)
        for i in 1...2 {
            let file = "Photo\(i).CR3"
            guard fm.contentsEqual(atPath: source.appendingPathComponent(file).path,
                                   andPath: destination.appendingPathComponent(file).path) else {
                throw Failure("RAW changed")
            }
        }
        windows.isQuitting = true
        reopened.close()
        print("CHECK passed")
    }
}
